import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

import '../state/workspace.dart';
import 'clipped_text.dart';
import 'dialogs.dart';
import 'fields.dart';
import 'filter_editor.dart' show filterPropertyIcon, showPopover;
import 'style.dart';
import 'toast.dart';

/// What is selected in the diagram: a status (by value) or a move (by its
/// index in the type's transitions).
typedef StatusSelection = ({String? status, int? move});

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
class ColorSwatches extends StatelessWidget {
  const ColorSwatches({super.key, required this.selected, required this.onPick});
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
          child: ColorSwatches(selected: s.color, onPick: (hex) => _edit('Edit $noun', (s) => copyOption(s, color: hex, clearColor: hex == null))),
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

// ------------------------------------------------------- template helpers

const _status = DocTemplate.status;

/// Saves template [key] changed by [change]; one undo step named [label].
void saveTemplate(Workspace ws, String key, String label, DocTemplate Function(DocTemplate t) change) {
  final t = ws.project.template(key);
  if (t == null) return;
  ws.mutate(label: label, (p) => p.defineTemplate(change(t)));
}

/// [t] with field [f] in place of the field of its key.
DocTemplate withField(DocTemplate t, FieldDef f) => t.copyWith(fields: [for (final x in t.fields) x.key == f.key ? f : x]);

/// [t] with rule [r] in place of its rule of [kind] on [field] (by default
/// [r]'s own), or added.
DocTemplate withRule(DocTemplate t, FieldRule r, {RuleKind? kind, String? field}) {
  final k = kind ?? r.kind;
  final on = field ?? r.field;
  final rules = [...t.rules];
  final i = rules.indexWhere((x) => x.kind == k && x.field == on);
  i < 0 ? rules.add(r) : rules[i] = r;
  return t.copyWith(rules: rules);
}

DocTemplate withoutRule(DocTemplate t, RuleKind kind, String field) =>
    t.copyWith(rules: [for (final r in t.rules) if (r.kind != kind || r.field != field) r]);

/// [t] without field [key], its rules and its starting value (the status
/// taking the rules on statuses with it).
DocTemplate withoutField(DocTemplate t, String key) => t.copyWith(
  fields: [for (final f in t.fields) if (f.key != key) f],
  rules: [
    for (final r in t.rules)
      if (r.field != key && !(key == _status && r.kind == RuleKind.needed)) r,
  ],
  values: {for (final e in t.values.entries) if (e.key != key) e.key: e.value},
);

/// Choice field [f] of [t] as a type, so the type diagram and editors
/// serve: its values as statuses, its moves rule as transitions, its
/// starting value as the initial status.
TypeDef proxyOf(DocTemplate t, FieldDef f) => TypeDef(
  key: f.key == _status ? t.key : f.key,
  label: f.label,
  statuses: f.options,
  initial: switch (t.values[f.key]) {
    final String v when f.option(v) != null => v,
    _ => null,
  },
  transitions: t.rule(RuleKind.moves, f.key)?.moves,
);

/// [t] with field [f] as [proxy] says: its values, its moves (none: the
/// moves rule goes), its starting value; what named a value gone goes.
DocTemplate fromProxy(DocTemplate t, FieldDef f, TypeDef proxy) {
  final field = f.copyWith(options: proxy.statuses);
  bool has(String v) => field.option(v) != null;
  var next = withField(t, field);
  next = proxy.transitions == null
      ? withoutRule(next, RuleKind.moves, f.key)
      : withRule(next, FieldRule(kind: RuleKind.moves, field: f.key, moves: proxy.transitions!));
  final values = {...next.values};
  if (proxy.initial != null) values[f.key] = proxy.initial;
  switch (values[f.key]) {
    case final String v when !has(v):
      values.remove(f.key);
    case final List<Object?> l:
      values[f.key] = [for (final v in l) if (has('$v')) v];
  }
  return next.copyWith(
    values: values,
    rules: [
      for (final r in next.rules)
        if (f.key == _status && r.kind == RuleKind.needed) r.copyWith(when: [for (final s in r.when) if (has(s)) s]) else r,
    ],
  );
}

/// The moves of a field that allows any: one to each value.
List<Transition> anyMoves(FieldDef f) => [
  for (final o in f.options) Transition(to: o.value, label: '${f.key == _status ? 'Mark as' : 'Set to'} ${o.name.toLowerCase()}'),
];

/// The rules [f] can still take in [t]: moves (a choice of one, with
/// values), range (a number), needed (any field but the status, in a
/// template with statuses).
List<RuleKind> rulesFor(DocTemplate t, FieldDef f) => [
  if (f.kind == FieldKind.choice && f.options.length > 1) RuleKind.moves,
  if (f.kind == FieldKind.number) RuleKind.range,
  if (f.key != _status && (t.statusField?.options.isNotEmpty ?? false)) RuleKind.needed,
].where((k) => t.rule(k, f.key) == null).toList();

String ruleKindLabel(RuleKind k) => switch (k) {
  RuleKind.moves => 'Moves between values',
  RuleKind.range => 'Number range',
  RuleKind.needed => 'Needed in statuses',
};

IconData ruleIcon(RuleKind k) => switch (k) {
  RuleKind.moves => Icons.alt_route_rounded,
  RuleKind.range => Icons.straighten_rounded,
  RuleKind.needed => Icons.priority_high_rounded,
};

/// What rule [r] of [t] says, in words.
String ruleText(DocTemplate t, FieldRule r) {
  final f = t.field(r.field);
  return r.describe(
    f?.name ?? r.field,
    statusName: (s) => t.statusField?.option(s)?.name ?? s,
    valueName: (v) => f?.option(v)?.name ?? (v == 'true' ? 'Yes' : v == 'false' ? 'No' : v),
  );
}

bool _blankValue(Object? v) => v == null || (v is String && v.trim().isEmpty) || (v is List && v.isEmpty);

/// A new rule of [kind] on field [field] of template [key], opened on its
/// page.
void addRuleFlow(Workspace ws, String key, RuleKind kind, String field) {
  final t = ws.project.template(key);
  final f = t?.field(field);
  if (t == null || f == null) return;
  final rule = switch (kind) {
    RuleKind.moves => FieldRule(kind: kind, field: field, moves: anyMoves(f)),
    RuleKind.range => FieldRule(kind: kind, field: field),
    RuleKind.needed => FieldRule(kind: kind, field: field),
  };
  saveTemplate(ws, key, 'Add rule', (t) => withRule(t, rule));
  if (ws.project.template(key)?.rule(kind, field) != null) ws.openRule(key, kind, field);
}

/// A page's top line: its template (a link back to it), then what the
/// page is.
class _Breadcrumb extends StatelessWidget {
  const _Breadcrumb({required this.template, required this.icon, required this.text});
  final DocTemplate template;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    return Row(
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => ws.openTemplate(template.key),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(iconNamed(template.icon) ?? Icons.description_outlined, size: 14, color: hexColor(template.color) ?? scheme.onSurfaceVariant),
                const SizedBox(width: 4),
                Text(template.title, style: muted),
              ],
            ),
          ),
        ),
        Icon(Icons.chevron_right_rounded, size: 14, color: scheme.onSurfaceVariant),
        Icon(icon, size: 14, color: scheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Flexible(child: ClippedText(text, style: muted)),
      ],
    );
  }
}

/// A section heading with a line of help, and something on its right.
Widget pageSection(BuildContext context, String title, String help, {Widget? trailing}) {
  final scheme = Theme.of(context).colorScheme;
  return Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 6,
          children: [
            Text(title, style: TextStyle(fontSize: 11.5, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
            ?trailing,
          ],
        ),
        const SizedBox(height: 4),
        Text(help, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
      ],
    ),
  );
}

Widget _toggle(BuildContext context, String label, String help, bool value, ValueChanged<bool> onChanged) => PropertyRow(
  label: label,
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Switch(value: value, onChanged: onChanged),
      const SizedBox(width: 8),
      Flexible(child: Text(help, style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant))),
    ],
  ),
);

Widget _gone(BuildContext context, String what, VoidCallback back) => Center(
  child: Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text('This $what no longer exists.', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      TextButton(onPressed: back, child: const Text('Back')),
    ],
  ),
);

Widget _page(List<Widget> children, {double maxWidth = 1000}) => SingleChildScrollView(
  padding: const EdgeInsets.fromLTRB(16, 0, 24, 120),
  child: Center(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Padding(
        padding: const EdgeInsets.only(left: 28, top: 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
    ),
  ),
);

/// A rule in a list: its icon and what it says; click to open it.
class RuleTile extends StatelessWidget {
  const RuleTile({super.key, required this.template, required this.rule});
  final DocTemplate template;
  final FieldRule rule;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => ws.openRule(template.key, rule.kind, rule.field),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        child: Row(
          children: [
            Icon(ruleIcon(rule.kind), size: 16, color: scheme.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(child: Text(ruleText(template, rule), style: const TextStyle(fontSize: 13))),
            Icon(Icons.chevron_right_rounded, size: 18, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// "Add a rule" for field [field] of [template] (null: any field), as a
/// menu of the rules each can still take.
class AddRuleButton extends StatelessWidget {
  const AddRuleButton({super.key, required this.template, this.field});
  final DocTemplate template;
  final FieldDef? field;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final t = template;
    final options = [
      for (final f in field == null ? t.fields : [field!])
        for (final k in rulesFor(t, f)) (f, k),
    ];
    return Builder(
      builder: (button) => TextButton.icon(
        style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant, visualDensity: VisualDensity.compact),
        icon: const Icon(Icons.add_rounded, size: 16),
        label: const Text('Add a rule'),
        onPressed: options.isEmpty
            ? null
            : () async {
                final box = button.findRenderObject()! as RenderBox;
                final choice = await menuAt(button, box.localToGlobal(box.size.bottomLeft(Offset.zero)), [
                  for (final (f, k) in options)
                    optionItem(
                      '${k.name} ${f.key}',
                      field == null ? '${f.name}: ${ruleKindLabel(k).toLowerCase()}' : ruleKindLabel(k),
                      icon: ruleIcon(k),
                      description: switch (k) {
                        RuleKind.moves => 'Only the moves drawn, like a status',
                        RuleKind.range => 'A lowest and a highest value, whole or not',
                        RuleKind.needed => "Can't be empty in the statuses chosen",
                      },
                    ),
                ]);
                if (choice == null) return;
                final [kind, key] = choice.split(' ');
                addRuleFlow(ws, t.key, RuleKind.parse(kind)!, key);
              },
      ),
    );
  }
}

// ---------------------------------------------------------- field panel

/// A field of a template in the side panel, beside the template's page:
/// its name and meaning, how it shows and what documents start with, its
/// values (a list, dragged to reorder), and the rules on it. Every change
/// is saved at once, one undo step each.
class FieldPanel extends StatefulWidget {
  const FieldPanel({super.key, required this.templateKey, required this.fieldKey});
  final String templateKey;
  final String fieldKey;

  @override
  State<FieldPanel> createState() => _FieldPanelState();
}

class _FieldPanelState extends State<FieldPanel> {
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  final _meaning = TextEditingController();
  final _meaningFocus = FocusNode();

  Workspace get _ws => WorkspaceScope.read(context);
  FieldDef? get _f => _ws.project.template(widget.templateKey)?.field(widget.fieldKey);

  void _save(String label, DocTemplate Function(DocTemplate t) change) => saveTemplate(_ws, widget.templateKey, label, change);
  void _saveField(String label, FieldDef Function(FieldDef f) change) =>
      _save(label, (t) => withField(t, change(t.field(widget.fieldKey)!)));

  @override
  void initState() {
    super.initState();
    _nameFocus.addListener(() {
      final f = _f;
      final v = _name.text.trim();
      if (!_nameFocus.hasFocus && f != null && v.isNotEmpty && v != f.name) _saveField('Rename field', (f) => f.copyWith(label: v));
    });
    _meaningFocus.addListener(() {
      final f = _f;
      final v = _meaning.text.trim();
      if (!_meaningFocus.hasFocus && f != null && v != (f.description ?? '')) {
        _saveField('Edit field', (f) => FieldDef.fromJson(f.key, {...f.toJson(), 'description': v.isEmpty ? null : v}));
      }
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _nameFocus.dispose();
    _meaning.dispose();
    _meaningFocus.dispose();
    super.dispose();
  }

  Future<void> _addValue(FieldDef f) async {
    final name = (await promptText(context, title: f.key == _status ? 'New status' : 'New value', hint: 'e.g. In progress', action: 'Add'))
        ?.trim();
    if (name == null || name.isEmpty || !mounted) return;
    final value = freshValue(f.options.map((o) => o.value), name);
    final color = colorHex(tagPalette[(f.options.length * 5) % tagPalette.length]);
    _saveField('Add value', (f) => f.copyWith(options: [...f.options, FieldOption(value, label: name, color: color)]));
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final t = ws.project.template(widget.templateKey);
    final f = t?.field(widget.fieldKey);
    if (t == null || f == null) {
      return Center(child: Text('This field no longer exists.', style: muted));
    }
    if (!_nameFocus.hasFocus && _name.text != f.name) _name.text = f.name;
    if (!_meaningFocus.hasFocus && _meaning.text != (f.description ?? '')) _meaning.text = f.description ?? '';
    final isStatus = f.key == _status;
    final count = ws.project.artifacts.where((a) => a.type == t.key && (isStatus ? a.status != null : a.fields[f.key] != null)).length;
    final effective = t.effectiveFields[f.key]!;
    void save(String label, TypeDef Function(TypeDef p) change) =>
        _save(label, (t) => fromProxy(t, t.field(f.key)!, change(proxyOf(t, t.field(f.key)!))));
    final shared = [
      for (final k in ws.project.schema.fields[f.key]?.types ?? const <String>[])
        if (k != t.key) ws.project.schema.type(k)?.name ?? k,
    ];
    final rules = t.rulesOn(f.key);

    // A switch with its label and what it does, across the panel.
    Widget toggle(String label, String help, bool value, ValueChanged<bool> onChanged) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                Text(help, style: muted.copyWith(fontSize: 12)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 60),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Icon(iconNamed(t.icon) ?? Icons.description_outlined, size: 14, color: hexColor(t.color) ?? scheme.onSurfaceVariant),
                    ),
                    TextSpan(text: ' ${t.title} '),
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Icon(Icons.chevron_right_rounded, size: 14, color: scheme.onSurfaceVariant),
                    ),
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Icon(filterPropertyIcon(ws.project, f.key), size: 14, color: scheme.onSurfaceVariant),
                    ),
                    TextSpan(text: ' ${isStatus ? 'Status' : 'Field'} · ${fieldKindLabel(f.kind).toLowerCase()}'),
                  ],
                ),
                style: muted,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            // On a rule's page the panel shows the rule's field: nothing to close.
            if (ws.openedTemplate != null)
            IconButton(
              tooltip: 'Close',
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              icon: const Icon(Icons.close_rounded),
              onPressed: ws.closeField,
            ),
          ],
        ),
        TextField(
          controller: _name,
          focusNode: _nameFocus,
          onSubmitted: (_) => _nameFocus.unfocus(),
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -0.3),
          decoration: const InputDecoration(border: InputBorder.none, filled: false, hintText: 'Name', contentPadding: EdgeInsets.symmetric(vertical: 4)),
        ),
        TextField(
          controller: _meaning,
          focusNode: _meaningFocus,
          maxLines: null,
          onSubmitted: (_) => _meaningFocus.unfocus(),
          style: TextStyle(fontSize: 13.5, color: scheme.onSurfaceVariant),
          decoration: const InputDecoration(
            border: InputBorder.none,
            filled: false,
            isDense: true,
            hintText: 'What it records',
            contentPadding: EdgeInsets.symmetric(vertical: 4),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          [
            '$count document${count == 1 ? '' : 's'} with a value.',
            if (shared.isNotEmpty) 'Also a field of ${shared.join(', ')}: one field for Kanban views, filters and search.',
          ].join(' '),
          style: muted,
        ),
        const Divider(height: 24),

        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text('New documents start with', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: FieldValueEditor(
            field: effective,
            value: t.values[f.key],
            onSet: (v) => _save('Set starting value', (t) {
              final values = {...t.values};
              _blankValue(v) ? values.remove(f.key) : values[f.key] = v;
              return t.copyWith(values: values);
            }),
          ),
        ),
        const SizedBox(height: 6),
        if (!isStatus)
          toggle('On cards', 'Shown on whiteboard and Kanban cards', f.onCards, (v) => _saveField('Edit field', (f) => f.copyWith(onCards: v))),
        if (f.isChoice && !isStatus)
          toggle('Other values', 'A value outside the list is accepted too', f.open, (v) => _saveField('Edit field', (f) => f.copyWith(open: v))),
        if (!isStatus)
          toggle('Required', 'Never empty: documents start with the value above and can\'t clear it', f.required, (v) {
            if (v && _blankValue(t.values[f.key])) {
              // A starting value first: a choice's first value, a checkbox's no.
              final start = f.kind == FieldKind.choice
                  ? f.options.firstOrNull?.value
                  : f.kind == FieldKind.checkbox
                  ? false
                  : null;
              if (start == null) {
                showToast(context, 'Give it a starting value first.');
                return;
              }
              _save('Required field', (t) => withField(t, f.copyWith(required: true)).copyWith(values: {...t.values, f.key: start}));
              return;
            }
            _saveField('Edit field', (f) => f.copyWith(required: v));
          }),
        const Divider(height: 24),

        if (f.isChoice) ...[
          pageSection(
            context,
            isStatus ? 'STATUSES' : 'VALUES',
            isStatus
                ? 'Where a document can stand, in order: drag to reorder. Which can become which is a rule, below.'
                : 'What it can be set to${f.kind == FieldKind.choices ? ', several at once' : ''}, in order: drag to reorder.',
          ),
          ValueList(type: proxyOf(t, f), fieldKey: isStatus ? null : f.key, onSave: save),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant, visualDensity: VisualDensity.compact),
              onPressed: () => _addValue(f),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: Text(isStatus ? 'Add a status' : 'Add a value'),
            ),
          ),
          const Divider(height: 24),
        ],

        pageSection(context, 'RULES ON IT', 'Checked whenever a value is set, by you or by an AI agent: a change that breaks one is refused.'),
        for (final r in rules) RuleTile(template: t, rule: r),
        if (rules.isEmpty && rulesFor(t, f).isEmpty) Text('None for this kind of field.', style: muted),
        Align(alignment: Alignment.centerLeft, child: AddRuleButton(template: t, field: f)),
        const Divider(height: 24),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: scheme.error, visualDensity: VisualDensity.compact),
            icon: const Icon(Icons.delete_outline_rounded, size: 16),
            label: Text('Remove ${f.name} from ${t.title}'),
            onPressed: () async {
              final ok = await confirm(
                context,
                title: 'Remove ${f.name} from ${t.title}?',
                message: [
                  if (count == 0) 'No document has a value in it.' else 'Its $count document${count == 1 ? '' : 's'} keep their value, no longer shown.',
                  if (rules.isNotEmpty) 'Its rules go with it.',
                ].join(' '),
                action: 'Remove',
                destructive: true,
              );
              if (!ok) return;
              ws.closeField();
              _save('Remove field', (t) => withoutField(t, f.key));
            },
          ),
        ),
        ],
      ),
    );
  }
}

/// The values of a choice field (or the statuses), top to bottom: each
/// with a handle to drag it, its colour, its name and what it means,
/// edited in place.
class ValueList extends StatelessWidget {
  const ValueList({super.key, required this.type, required this.onSave, this.fieldKey});

  /// The field as a type ([proxyOf]): its values are the statuses.
  final TypeDef type;

  /// Set for a field other than the status: values have no strike-through.
  final String? fieldKey;
  final void Function(String label, TypeDef Function(TypeDef t) change) onSave;

  @override
  Widget build(BuildContext context) {
    final options = type.statuses;
    return ReorderableListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      onReorderItem: (from, to) => onSave('Reorder ${fieldKey == null ? 'statuses' : 'values'}', (t) {
        final list = [...t.statuses];
        list.insert(to, list.removeAt(from));
        return copyType(t, statuses: list);
      }),
      children: [
        for (final (i, o) in options.indexed)
          _ValueRow(key: ValueKey(o.value), index: i, type: type, option: o, fieldKey: fieldKey, onSave: onSave),
      ],
    );
  }
}

class _ValueRow extends StatefulWidget {
  const _ValueRow({
    super.key,
    required this.index,
    required this.type,
    required this.option,
    required this.fieldKey,
    required this.onSave,
  });
  final int index;
  final TypeDef type;
  final FieldOption option;
  final String? fieldKey;
  final _Saver onSave;

  @override
  State<_ValueRow> createState() => _ValueRowState();
}

class _ValueRowState extends State<_ValueRow> {
  late final _name = TextEditingController(text: widget.option.name);
  late final _meaning = TextEditingController(text: widget.option.description ?? '');
  final _nameFocus = FocusNode();
  final _meaningFocus = FocusNode();

  String get _noun => widget.fieldKey == null ? 'status' : 'value';

  void _edit(String label, FieldOption Function(FieldOption s) change) => widget.onSave(
    label,
    (t) => copyType(t, statuses: [for (final s in t.statuses) s.value == widget.option.value ? change(s) : s]),
  );

  @override
  void initState() {
    super.initState();
    _nameFocus.addListener(() {
      final v = _name.text.trim();
      if (_nameFocus.hasFocus) return;
      if (v.isEmpty) {
        _name.text = widget.option.name;
      } else if (v != widget.option.name) {
        _edit('Rename $_noun', (s) => copyOption(s, label: v));
      }
    });
    _meaningFocus.addListener(() {
      final v = _meaning.text.trim();
      if (!_meaningFocus.hasFocus && v != (widget.option.description ?? '')) _edit('Edit $_noun', (s) => copyOption(s, description: v));
    });
  }

  @override
  void didUpdateWidget(_ValueRow old) {
    super.didUpdateWidget(old);
    if (!_nameFocus.hasFocus && _name.text != widget.option.name) _name.text = widget.option.name;
    final meaning = widget.option.description ?? '';
    if (!_meaningFocus.hasFocus && _meaning.text != meaning) _meaning.text = meaning;
  }

  @override
  void dispose() {
    _name.dispose();
    _meaning.dispose();
    _nameFocus.dispose();
    _meaningFocus.dispose();
    super.dispose();
  }

  Future<void> _remove() async {
    final ws = WorkspaceScope.read(context);
    final t = widget.type;
    final s = widget.option;
    final field = widget.fieldKey;
    final inIt = field == null
        ? ws.project.artifacts.where((a) => a.type == t.key && a.status == s.value).length
        : ws.project.artifacts.where((a) => switch (a.fields[field]) {
            final List<Object?> l => l.contains(s.value),
            final v => v == s.value,
          }).length;
    final ok = await confirm(
      context,
      title: 'Remove the $_noun "${s.name}"?',
      message: [
        if (inIt > 0)
          field == null
              ? '$inIt document${inIt == 1 ? ' is' : 's are'} in it and keep it, shown as unknown.'
              : '$inIt document${inIt == 1 ? ' has' : 's have'} it and keep it, unknown to the field.',
        'Moves to it go; moves from it leave from the other ${field == null ? 'statuses' : 'values'} only.',
      ].join(' '),
      action: 'Remove',
      destructive: true,
    );
    if (ok) widget.onSave('Remove $_noun', (t) => withoutStatus(t, s.value));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final o = widget.option;
    final color = hexColor(o.color);
    final isStatus = widget.fieldKey == null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(2, 4, 2, 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ReorderableDragStartListener(
                index: widget.index,
                child: MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: Tooltip(
                    message: 'Drag to reorder',
                    waitDuration: const Duration(milliseconds: 600),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(2, 6, 2, 6),
                      child: Icon(Icons.drag_indicator_rounded, size: 18, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ),
              ),
              Builder(
                builder: (dot) => Tooltip(
                  message: 'Colour',
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => showPopover<void>(
                      dot,
                      (popover) => Padding(
                        padding: const EdgeInsets.all(10),
                        child: ColorSwatches(
                          selected: o.color,
                          onPick: (hex) {
                            Navigator.pop(popover);
                            _edit('Edit $_noun', (s) => copyOption(s, color: hex, clearColor: hex == null));
                          },
                        ),
                      ),
                      width: 260,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(9),
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: color == null ? Border.all(color: scheme.outline) : null,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _name,
                      focusNode: _nameFocus,
                      onSubmitted: (_) => _nameFocus.unfocus(),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        decoration: o.strike ? TextDecoration.lineThrough : null,
                      ),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        filled: false,
                        isDense: true,
                        hintText: isStatus ? 'Status' : 'Value',
                        contentPadding: const EdgeInsets.only(top: 7, bottom: 2),
                      ),
                    ),
                    TextField(
                      controller: _meaning,
                      focusNode: _meaningFocus,
                      maxLines: null,
                      style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        filled: false,
                        isDense: true,
                        hintText: 'What it means',
                        contentPadding: const EdgeInsets.only(top: 2, bottom: 6),
                      ),
                    ),
                  ],
                ),
              ),
              if (isStatus)
                IconButton(
                  tooltip: o.strike ? 'Looks done: titles struck through' : 'Make it look done: titles struck through',
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  isSelected: o.strike,
                  icon: Icon(Icons.format_strikethrough_rounded, color: o.strike ? scheme.primary : scheme.onSurfaceVariant),
                  onPressed: () => _edit('Edit status', (s) => copyOption(s, strike: !s.strike)),
                ),
              IconButton(
                tooltip: 'Remove',
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                icon: Icon(Icons.close_rounded, color: scheme.onSurfaceVariant),
                onPressed: _remove,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ----------------------------------------------------------- rule page

/// A rule of a template as a page: what it says, the field it is on, and
/// its settings: the moves drawn between a field's values, a number's
/// range, the statuses a field is needed in.
class RulePage extends StatefulWidget {
  const RulePage({super.key, required this.templateKey, required this.kind, required this.fieldKey});
  final String templateKey;
  final RuleKind kind;
  final String fieldKey;

  @override
  State<RulePage> createState() => _RulePageState();
}

class _RulePageState extends State<RulePage> {
  final _min = TextEditingController();
  final _minFocus = FocusNode();
  final _max = TextEditingController();
  final _maxFocus = FocusNode();
  StatusSelection _selection = (status: null, move: null);

  Workspace get _ws => WorkspaceScope.read(context);
  FieldRule? get _r => _ws.project.template(widget.templateKey)?.rule(widget.kind, widget.fieldKey);

  void _save(String label, FieldRule Function(FieldRule r) change) => saveTemplate(
    _ws,
    widget.templateKey,
    label,
    (t) => withRule(t, change(t.rule(widget.kind, widget.fieldKey)!), kind: widget.kind, field: widget.fieldKey),
  );

  @override
  void initState() {
    super.initState();
    _minFocus.addListener(() => _minFocus.hasFocus ? null : _saveRange());
    _maxFocus.addListener(() => _maxFocus.hasFocus ? null : _saveRange());
  }

  @override
  void didUpdateWidget(RulePage old) {
    super.didUpdateWidget(old);
    if (old.fieldKey != widget.fieldKey || old.kind != widget.kind) _selection = (status: null, move: null);
  }

  @override
  void dispose() {
    _min.dispose();
    _minFocus.dispose();
    _max.dispose();
    _maxFocus.dispose();
    super.dispose();
  }

  static String _number(num? n) => n == null ? '' : (n == n.roundToDouble() ? '${n.round()}' : '$n');

  void _saveRange() {
    final r = _r;
    if (r == null) return;
    num? read(TextEditingController c, num? was) {
      final text = c.text.trim();
      if (text.isEmpty) return null;
      final n = num.tryParse(text);
      if (n == null) c.text = _number(was);
      return n ?? was;
    }

    final min = read(_min, r.min);
    final max = read(_max, r.max);
    if (min == r.min && max == r.max) return;
    _save('Edit range', (r) => r.copyWith(min: min, clearMin: min == null, max: max, clearMax: max == null));
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final t = ws.project.template(widget.templateKey);
    final r = t?.rule(widget.kind, widget.fieldKey);
    final f = t?.field(widget.fieldKey);
    if (t == null || r == null || f == null) return _gone(context, 'rule', ws.closeRule);
    if (!_minFocus.hasFocus && _min.text != _number(r.min)) _min.text = _number(r.min);
    if (!_maxFocus.hasFocus && _max.text != _number(r.max)) _max.text = _number(r.max);
    final isStatus = f.key == _status;
    final noun = isStatus ? 'status' : 'value';

    // Fields this rule can move to: those it suits that have none like it.
    final others = [
      for (final o in t.fields)
        if (o.key != f.key && rulesFor(t, o).contains(r.kind)) o,
    ];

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

    final children = <Widget>[];
    switch (r.kind) {
      case RuleKind.moves:
        final proxy = proxyOf(t, f);
        void save(String label, TypeDef Function(TypeDef p) change) =>
            saveTemplate(ws, t.key, label, (t) => fromProxy(t, t.field(f.key)!, change(proxyOf(t, t.field(f.key)!))));
        var selection = _selection;
        if (selection.status != null && f.option(selection.status!) == null) selection = (status: null, move: null);
        if (selection.move != null && selection.move! >= r.moves.length) selection = (status: null, move: null);
        children.addAll([
          pageSection(
            context,
            'MOVES',
            'Which $noun can become which. Drag from one $noun to another to draw a move; click a move to rename it or say what it needs. '
                'A document goes through the ${isStatus ? 'statuses' : 'values'} between in one go${isStatus ? '' : '; a first value, or none, is always allowed'}.',
          ),
          StatusMachine(
            type: proxy,
            selection: selection,
            onSelect: (s) => setState(() => _selection = s),
            onConnect: (from, to) {
              if (from == to) return;
              final moves = [
                ...r.moves,
                Transition(from: [?from], to: to, label: '${isStatus ? 'Mark as' : 'Set to'} ${(f.option(to)?.name ?? to).toLowerCase()}'),
              ];
              _save('Add move', (r) => r.copyWith(moves: moves));
              setState(() => _selection = (status: null, move: moves.length - 1));
            },
          ),
          const SizedBox(height: 10),
          if (selection.status case final value?)
            _StatusEditor(
              key: ValueKey('rule-value-$value'),
              type: proxy,
              value: value,
              fieldKey: isStatus ? null : f.key,
              onSave: save,
              onDeleted: () => setState(() => _selection = (status: null, move: null)),
            )
          else if (selection.move case final index?)
            _MoveEditor(
              key: ValueKey('rule-move-$index-${r.moves.length}'),
              type: proxy,
              index: index,
              noun: noun,
              onSave: save,
              onDeleted: () => setState(() => _selection = (status: null, move: null)),
            ),
        ]);
      case RuleKind.range:
        children.addAll([
          pageSection(context, 'RANGE', 'A value outside it is refused. Leave a side empty for no limit.'),
          PropertyRow(
            label: 'Between',
            child: Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                numberBox(_min, _minFocus, 'no lowest'),
                Text('and', style: muted),
                numberBox(_max, _maxFocus, 'no highest'),
              ],
            ),
          ),
          _toggle(context, 'Whole numbers', 'No fractions, like 2.5', r.whole, (v) => _save('Edit range', (r) => r.copyWith(whole: v))),
        ]);
      case RuleKind.needed:
        final statuses = t.statusField?.options ?? const <FieldOption>[];
        children.addAll([
          pageSection(
            context,
            'NEEDED WHEN A DOCUMENT IS',
            "${t.title} documents can't reach these statuses, nor stay in them, with ${f.name} empty. Where they start is never held back.",
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final st in statuses)
                FilterChip(
                  label: Text(st.name),
                  selected: r.when.contains(st.value),
                  onSelected: (on) => _save(
                    'Edit rule',
                    (r) => r.copyWith(when: on ? [...r.when, st.value] : [for (final v in r.when) if (v != st.value) v]),
                  ),
                ),
            ],
          ),
          if (f.isChoice || f.kind == FieldKind.checkbox) ...[
            const SizedBox(height: 18),
            pageSection(
              context,
              'AND ONLY AS',
              'Pick values to ask for one of them there, not just any value (a fixed bug needs its build Built). None picked: any value will do.',
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (value, name) in f.kind == FieldKind.checkbox
                    ? const [('true', 'Yes'), ('false', 'No')]
                    : [for (final o in f.options) (o.value, o.name)])
                  FilterChip(
                    label: Text(name),
                    selected: r.values.contains(value),
                    onSelected: (on) => _save(
                      'Edit rule',
                      (r) => r.copyWith(values: on ? [...r.values, value] : [for (final v in r.values) if (v != value) v]),
                    ),
                  ),
              ],
            ),
          ],
        ]);
    }

    return _page([
      _Breadcrumb(template: t, icon: ruleIcon(r.kind), text: 'Rule · ${ruleKindLabel(r.kind).toLowerCase()}'),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          ruleText(t, r),
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.4),
        ),
      ),
      PropertyRow(
        label: 'On',
        tooltip: 'The field it checks',
        child: others.isEmpty
            ? InkWell(
                borderRadius: BorderRadius.circular(4),
                onTap: () => ws.openField(t.key, f.key),
                child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(f.name, style: const TextStyle(fontSize: 13))),
              )
            : DropdownButton<String>(
                value: f.key,
                isDense: true,
                items: [for (final o in [f, ...others]) DropdownMenuItem(value: o.key, child: Text(o.name))],
                onChanged: (key) {
                  if (key == null || key == f.key) return;
                  final to = t.field(key)!;
                  final moved = switch (r.kind) {
                    // Moves name the values of the field they are on.
                    RuleKind.moves => FieldRule(kind: r.kind, field: key, moves: anyMoves(to)),
                    _ => r.copyWith(field: key),
                  };
                  saveTemplate(ws, t.key, 'Move rule', (t) => withRule(t, moved, kind: r.kind, field: f.key));
                  ws.openRule(t.key, r.kind, key);
                },
              ),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant, visualDensity: VisualDensity.compact),
          icon: const Icon(Icons.delete_outline_rounded, size: 16),
          label: const Text('Remove rule'),
          onPressed: () {
            ws.openTemplate(t.key);
            saveTemplate(ws, t.key, 'Remove rule', (t) => withoutRule(t, r.kind, f.key));
          },
        ),
      ),
      const Divider(height: 24),
      ...children,
    ]);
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
