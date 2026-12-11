import 'dart:ui' show PointMode;

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/workspace.dart';
import '../dialogs.dart';
import '../style.dart';
import 'board_nodes.dart';

/// What can be done to a selected connector beyond its look.
enum EdgeAction { label, makeRelation, makeDrawing }

/// The properties of what is selected on a whiteboard, docked under the
/// tool palette: a shape's kind, fill, outline and size of words; a text's
/// colour and size; a sticky's, card's or frame's colour; a connector's
/// colour, line, thickness, arrowheads and path, and whether it stands for
/// a relation.
class BoardInspector extends StatelessWidget {
  const BoardInspector({
    super.key,
    required this.nodes,
    required this.edge,
    required this.board,
    required this.project,
    required this.onChange,
    required this.onEdgeAction,
    required this.onRelationType,
    this.open = true,
    this.onOpen,
  });

  /// Shown in full; else a small button that opens it ([onOpen] with
  /// true), as the panel's own button closes it.
  final bool open;
  final void Function(bool open)? onOpen;

  final List<BoardNode> nodes;
  final BoardEdge? edge;
  final Board board;
  final Project project;

  /// Applies [change] to the selection (nodes and connector, as they are
  /// in [nodes] and [edge]) and saves it, as one undo step [label].
  final void Function(String label, void Function() change) onChange;
  final void Function(EdgeAction action) onEdgeAction;
  final void Function(String type) onRelationType;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sections = edge != null ? _edgeSections(context, edge!) : _nodeSections(context);
    if (sections.isEmpty) return const SizedBox.shrink();
    if (!open) {
      return Material(
        color: scheme.surfaceContainerLowest,
        elevation: 3,
        borderRadius: BorderRadius.circular(10),
        child: TextButton.icon(
          onPressed: () => onOpen?.call(true),
          icon: const Icon(Icons.tune_rounded, size: 16),
          label: const Text('Properties', style: TextStyle(fontSize: 12.5)),
        ),
      );
    }
    return Material(
      color: scheme.surfaceContainerLowest,
      elevation: 3,
      borderRadius: BorderRadius.circular(10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 244, minWidth: 244),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Stack(
            children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: sections),
              if (onOpen != null)
                Positioned(
                  top: -8,
                  right: -8,
                  child: IconButton(
                    tooltip: 'Hide the properties',
                    iconSize: 16,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => onOpen!(false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ nodes

  List<Widget> _nodeSections(BuildContext context) {
    if (nodes.isEmpty) return const [];
    bool all(bool Function(BoardNode n) test) => nodes.every(test);
    final shapes = all((n) => n.type == BoardNodeType.shape);
    final texts = all((n) => n.type == BoardNodeType.text);
    final stickies = all((n) => n.type == BoardNodeType.sticky);
    final cards = all((n) => n.type == BoardNodeType.artifact);
    final frames = all((n) => n.type == BoardNodeType.frame);
    final worded = all((n) => n.type == BoardNodeType.shape || n.type == BoardNodeType.text || n.type == BoardNodeType.sticky);
    final inked = all((n) => n.type == BoardNodeType.shape || n.type == BoardNodeType.text);
    T? same<T>(T? Function(BoardNode n) read) {
      final first = read(nodes.first);
      return nodes.every((n) => read(n) == first) ? first : null;
    }

    void set(String label, void Function(BoardNode n) change) => onChange(label, () => nodes.forEach(change));

    return [
      _Title(
        shapes
            ? (nodes.length == 1 ? 'Shape' : '${nodes.length} shapes')
            : texts
            ? 'Text'
            : stickies
            ? 'Sticky note'
            : cards
            ? (nodes.length == 1 ? 'Card' : '${nodes.length} cards')
            : frames
            ? 'Frame'
            : '${nodes.length} items',
      ),
      if (shapes) ...[
        const _Label('Shape'),
        _Choices<String>(
          value: same((n) => n.shape ?? 'rect'),
          options: const [
            ('rect', Icon(Icons.crop_square_rounded, size: 18), 'Rectangle'),
            ('ellipse', Icon(Icons.circle_outlined, size: 18), 'Ellipse'),
            ('polygon', Icon(Icons.hexagon_outlined, size: 18), 'Polygon'),
          ],
          onPick: (v) => set('Shape', (n) {
            n
              ..shape = v
              ..sides = v == 'polygon' ? n.sides ?? WorkspaceScope.read(context).polygonSides : null;
          }),
        ),
        if (nodes.every((n) => n.shape == 'polygon')) ...[
          const _Label('Sides'),
          _Stepper(
            value: same((n) => n.sides),
            min: BoardNode.minSides,
            max: BoardNode.maxSides,
            onSet: (v) {
              WorkspaceScope.read(context).polygonSides = v;
              set('Sides', (n) => n.sides = v);
            },
          ),
        ],
      ],
      if (shapes) ...[
        const _Label('Fill'),
        _Swatches(
          value: same((n) => n.color),
          none: true,
          defaultTooltip: 'The page colour',
          colors: stickyColors,
          onPick: (v) => set('Fill', (n) => n.color = v),
        ),
      ],
      if (inked) ...[
        _Label(shapes ? 'Outline' : texts ? 'Colour' : 'Outline and text'),
        _Swatches(
          value: same((n) => n.stroke),
          defaultTooltip: 'The usual ink',
          colors: {for (final MapEntry(:key, :value) in boardStrokeColors.entries) key: hexColor(value)!},
          onPick: (v) => set(shapes ? 'Outline' : 'Text colour', (n) => n.stroke = v),
        ),
      ],
      if (shapes) ...[
        const _Label('Outline width'),
        _Choices<double?>(
          value: same((n) => n.strokeWidth),
          nullable: true,
          options: const [
            (1.0, _LineSample(width: 1), 'Thin'),
            (null, _LineSample(width: 1.8), 'Regular'),
            (3.5, _LineSample(width: 3.5), 'Bold'),
            (6.0, _LineSample(width: 6), 'Extra bold'),
          ],
          onPick: (v) => set('Outline width', (n) => n.strokeWidth = v),
        ),
        const _Label('Outline line'),
        _Choices<String?>(
          value: same((n) => n.dash),
          nullable: true,
          options: const [
            (null, _LineSample(width: 2), 'Solid'),
            ('dashed', _LineSample(width: 2, dash: 'dashed'), 'Dashed'),
            ('dotted', _LineSample(width: 2.4, dash: 'dotted'), 'Dotted'),
          ],
          onPick: (v) => set('Outline line', (n) => n.dash = v),
        ),
      ],
      if (stickies || cards || frames) ...[
        const _Label('Colour'),
        _Swatches(
          value: same((n) => n.color),
          defaultTooltip: cards
              ? 'From its tags'
              : frames
              ? 'From what it holds'
              : 'Yellow',
          colors: stickyColors,
          onPick: (v) => set('Colour', (n) => n.color = v),
        ),
      ],
      if (worded) ...[
        const _Label('Size of words'),
        // Each preset is a size; any other can be typed.
        _Choices<double?>(
          value: same((n) => n.fontSize ?? baseFontSize(n)),
          options: const [
            (12.0, Text('S', style: TextStyle(fontSize: 12)), 'Small: 12'),
            (16.0, Text('M', style: TextStyle(fontSize: 14)), 'Regular: 16'),
            (24.0, Text('L', style: TextStyle(fontSize: 17)), 'Large: 24'),
            (32.0, Text('XL', style: TextStyle(fontSize: 16)), 'Extra large: 32'),
            (48.0, Text('XXL', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)), 'Huge: 48'),
          ],
          onPick: (v) => set('Size of words', (n) => n.fontSize = v),
        ),
        const SizedBox(height: 6),
        _SizeField(
          value: same((n) => n.fontSize ?? baseFontSize(n)),
          onSet: (v) => set('Size of words', (n) => n.fontSize = v),
        ),
      ],
    ];
  }

  /// The usual size of [n]'s words, when it sets none.
  static double baseFontSize(BoardNode n) => switch (n.type) {
    BoardNodeType.text => 18,
    BoardNodeType.sticky => 16,
    _ => 15,
  };


  // ------------------------------------------------------------ connectors

  List<Widget> _edgeSections(BuildContext context, BoardEdge e) {
    final scheme = Theme.of(context).colorScheme;
    final relation = e.relation == null ? null : project.relation(e.relation!);
    final cards = board.node(e.from)?.artifact != null && board.node(e.to)?.artifact != null;
    void set(String label, void Function() change) => onChange(label, change);
    final dash = e.dash ?? (e.relation != null || e.isLine ? 'solid' : 'dashed');
    return [
      _Title(
        relation != null
            ? 'Relation'
            : e.isLine
            ? (e.arrowheads == (false, false) ? 'Line' : 'Arrow')
            : 'Connector',
      ),
      if (relation != null) ...[
        Text(
          'Stands for a relation between the two documents: it shows in them too.',
          style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            PopupMenuButton<String>(
              tooltip: 'Relation type',
              onSelected: onRelationType,
              itemBuilder: (_) => [
                for (final t in {...suggestedRelationTypes, relation.type}) PopupMenuItem(value: t, height: 32, child: Text(t)),
              ],
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  border: Border.all(color: scheme.outlineVariant),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.link_rounded, size: 15, color: scheme.primary),
                    const SizedBox(width: 5),
                    Text(relation.type, style: const TextStyle(fontSize: 13)),
                    const Icon(Icons.arrow_drop_down_rounded, size: 18),
                  ],
                ),
              ),
            ),
          ],
        ),
        _Action(
          icon: Icons.draw_outlined,
          label: 'Turn into a drawing',
          tooltip: 'Keep the arrow, drop the relation (as deleting the connector would)',
          onPressed: () => onEdgeAction(EdgeAction.makeDrawing),
        ),
      ] else if (e.isLine && cards)
        _Action(
          icon: Icons.link_rounded,
          label: 'Make it a relation…',
          tooltip: 'Link the two documents with a typed relation, drawn by this connector',
          onPressed: () => onEdgeAction(EdgeAction.makeRelation),
        )
      else if (e.isLine)
        Text(
          'A drawing: it stands for nothing in the documents.',
          style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
        ),
      _Action(
        icon: Icons.label_outline_rounded,
        label: e.label == null ? 'Add a label…' : 'Label: ${e.label}',
        tooltip: 'Double-click the connector to edit its label too',
        onPressed: () => onEdgeAction(EdgeAction.label),
      ),
      const _Label('Colour'),
      _Swatches(
        value: e.color,
        defaultTooltip: relation != null ? 'Its relation type\'s' : 'The usual ink',
        colors: {for (final MapEntry(:key, :value) in boardStrokeColors.entries) key: hexColor(value)!},
        onPick: (v) => set('Colour', () => e.color = v),
      ),
      const _Label('Line'),
      _Choices<String>(
        value: dash,
        options: const [
          ('solid', _LineSample(width: 2), 'Solid'),
          ('dashed', _LineSample(width: 2, dash: 'dashed'), 'Dashed'),
          ('dotted', _LineSample(width: 2.4, dash: 'dotted'), 'Dotted'),
        ],
        onPick: (v) => set('Line', () => e.dash = v),
      ),
      const _Label('Thickness'),
      _Choices<double?>(
        value: e.width,
        nullable: true,
        options: const [
          (1.2, _LineSample(width: 1.2), 'Thin'),
          (null, _LineSample(width: 2.3), 'Regular'),
          (4.0, _LineSample(width: 4), 'Bold'),
          (7.0, _LineSample(width: 7), 'Extra bold'),
        ],
        onPick: (v) => set('Thickness', () => e.width = v),
      ),
      const _Label('Arrowheads'),
      _Choices<String>(
        value: switch (e.arrowheads) {
          (false, false) => 'none',
          (true, false) => 'start',
          (true, true) => 'both',
          _ => 'end',
        },
        options: const [
          ('none', Icon(Icons.horizontal_rule_rounded, size: 18), 'None'),
          ('end', Icon(Icons.arrow_forward_rounded, size: 18), 'At the end'),
          ('start', Icon(Icons.arrow_back_rounded, size: 18), 'At the start'),
          ('both', Icon(Icons.swap_horiz_rounded, size: 18), 'Both ends'),
        ],
        onPick: (v) => set('Arrowheads', () => e.heads = v),
      ),
      const _Label('Path'),
      Row(
        children: [
          _Choices<String>(
            value: e.style ?? (e.isLine ? BoardEdge.straight : board.edgeStyle),
            options: const [
              (BoardEdge.straight, Icon(Icons.timeline_rounded, size: 18), 'Straight'),
              (BoardEdge.curved, Icon(Icons.gesture_rounded, size: 18), 'Curved'),
            ],
            onPick: (v) => set(v == BoardEdge.curved ? 'Curve connector' : 'Straighten connector', () => e.style = v),
          ),
          if (e.points.isNotEmpty)
            IconButton(
              tooltip: 'Remove its bends (double-click one to remove it)',
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              onPressed: () => set('Remove bends', () => e.points = []),
              icon: const Icon(Icons.restart_alt_rounded),
            ),
        ],
      ),
    ];
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Text(text, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
  );
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10, bottom: 4),
    child: Text(
      text,
      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.tooltip, required this.onPressed});
  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: TextButton.icon(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        visualDensity: VisualDensity.compact,
        alignment: Alignment.centerLeft,
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
    ),
  );
}

/// A row of small toggles, one per option; the one equal to [value] is on.
/// − [value] + between [min] and [max] (blank, mixed, when null).
class _Stepper extends StatelessWidget {
  const _Stepper({required this.value, required this.min, required this.max, required this.onSet});
  final int? value;
  final int min;
  final int max;
  final void Function(int value) onSet;

  @override
  Widget build(BuildContext context) {
    final v = value;
    return Row(
      children: [
        IconButton.outlined(
          tooltip: 'Fewer',
          iconSize: 16,
          visualDensity: VisualDensity.compact,
          onPressed: v == null || v > min ? () => onSet(v == null ? min : v - 1) : null,
          icon: const Icon(Icons.remove_rounded),
        ),
        SizedBox(
          width: 40,
          child: Text(v == null ? '–' : '$v', textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        ),
        IconButton.outlined(
          tooltip: 'More',
          iconSize: 16,
          visualDensity: VisualDensity.compact,
          onPressed: v == null || v < max ? () => onSet(v == null ? max : v + 1) : null,
          icon: const Icon(Icons.add_rounded),
        ),
      ],
    );
  }
}

/// A size typed in board units: shows [value] (blank when the selection's
/// sizes differ) and sets what is entered (6 to 400) on Enter or leaving.
class _SizeField extends StatefulWidget {
  const _SizeField({required this.value, required this.onSet});
  final double? value;
  final void Function(double value) onSet;

  @override
  State<_SizeField> createState() => _SizeFieldState();
}

class _SizeFieldState extends State<_SizeField> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  /// The size just set, until the selection shows it (Enter then leaving
  /// the field sets it once).
  double? _sent;

  static String _show(double? v) => v == null ? '' : (v == v.roundToDouble() ? '${v.round()}' : '$v');

  @override
  void initState() {
    super.initState();
    _text.text = _show(widget.value);
    _focus.addListener(() {
      if (!_focus.hasFocus) _apply();
    });
  }

  @override
  void didUpdateWidget(_SizeField old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value) _sent = null;
    if (!_focus.hasFocus) _text.text = _show(widget.value);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _apply() {
    final v = double.tryParse(_text.text.trim().replaceAll(',', '.'));
    if (v == null) {
      _text.text = _show(widget.value);
      return;
    }
    final size = v.clamp(6.0, 400.0).roundToDouble();
    if (size != widget.value && size != _sent) {
      _sent = size;
      widget.onSet(size);
    }
    _text.text = _show(size);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        SizedBox(
          width: 72,
          child: TextField(
            controller: _text,
            focusNode: _focus,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: const TextStyle(fontSize: 13),
            decoration: const InputDecoration(isDense: true, hintText: 'Mixed'),
            onSubmitted: (_) => _apply(),
          ),
        ),
        const SizedBox(width: 6),
        Text('units', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
      ],
    );
  }
}

class _Choices<T> extends StatelessWidget {
  const _Choices({required this.value, required this.options, required this.onPick, this.nullable = false});
  final T? value;
  final List<(T?, Widget, String)> options;
  final void Function(T? value) onPick;

  /// Whether null is one of the options (else null means none is on).
  final bool nullable;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final (v, child, tooltip) in options)
          () {
            final on = v == value && (v != null || nullable);
            return Tooltip(
              message: tooltip,
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => onPick(v),
                child: Container(
                  width: 40,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: on ? scheme.primary.withValues(alpha: 0.16) : null,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: on ? scheme.primary : scheme.outlineVariant),
                  ),
                  child: IconTheme.merge(
                    data: IconThemeData(color: on ? scheme.primary : scheme.onSurfaceVariant),
                    child: DefaultTextStyle.merge(style: TextStyle(color: on ? scheme.primary : scheme.onSurface), child: child),
                  ),
                ),
              ),
            );
          }(),
      ],
    );
  }
}

/// Colour swatches: the usual (null), optionally none, then [colors] by
/// name.
class _Swatches extends StatelessWidget {
  const _Swatches({
    required this.value,
    required this.colors,
    required this.onPick,
    required this.defaultTooltip,
    this.none = false,
  });
  final String? value;
  final Map<String, Color> colors;
  final void Function(String? value) onPick;
  final String defaultTooltip;
  final bool none;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget swatch(String? v, String tooltip, Widget dot) {
      final on = v == value;
      return Tooltip(
        message: tooltip,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => onPick(v),
          child: Container(
            width: 26,
            height: 26,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: on ? scheme.primary : Colors.transparent, width: 2),
            ),
            child: dot,
          ),
        ),
      );
    }

    BoxDecoration circle(Color c) => BoxDecoration(
      color: c,
      shape: BoxShape.circle,
      border: Border.all(color: scheme.outline.withValues(alpha: 0.6), width: 0.6),
    );
    return Wrap(
      spacing: 2,
      runSpacing: 2,
      children: [
        swatch(
          null,
          'Usual: $defaultTooltip',
          Container(
            decoration: circle(scheme.surfaceContainerHigh),
            child: Icon(Icons.format_color_reset_outlined, size: 12, color: scheme.onSurfaceVariant),
          ),
        ),
        if (none)
          swatch(
            BoardNode.noFill,
            'None: an outline only',
            Container(
              decoration: circle(Colors.transparent),
              child: CustomPaint(painter: _SlashPainter(scheme.error)),
            ),
          ),
        for (final MapEntry(:key, :value) in colors.entries)
          swatch(key, key[0].toUpperCase() + key.substring(1), Container(decoration: circle(value))),
      ],
    );
  }
}

class _SlashPainter extends CustomPainter {
  _SlashPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawLine(
    Offset(size.width * 0.2, size.height * 0.8),
    Offset(size.width * 0.8, size.height * 0.2),
    Paint()
      ..color = color
      ..strokeWidth = 1.4,
  );

  @override
  bool shouldRepaint(_SlashPainter old) => old.color != color;
}

/// A short line drawn as an option shows it: [width] thick, [dash]ed.
class _LineSample extends StatelessWidget {
  const _LineSample({required this.width, this.dash = 'solid'});
  final double width;
  final String dash;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(24, 12),
    painter: _LineSamplePainter(width, dash, IconTheme.of(context).color ?? Colors.grey),
  );
}

class _LineSamplePainter extends CustomPainter {
  _LineSamplePainter(this.width, this.dash, this.color);
  final double width;
  final String dash;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = width
      ..strokeCap = dash == 'dotted' ? StrokeCap.round : StrokeCap.butt;
    final y = size.height / 2;
    switch (dash) {
      case 'dashed':
        for (var x = 0.0; x < size.width; x += 8) {
          canvas.drawLine(Offset(x, y), Offset(x + 5, y), paint);
        }
      case 'dotted':
        for (var x = 1.5; x < size.width; x += 5.5) {
          canvas.drawPoints(PointMode.points, [Offset(x, y)], paint);
        }
      default:
        canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_LineSamplePainter old) => old.width != width || old.dash != dash || old.color != color;
}
