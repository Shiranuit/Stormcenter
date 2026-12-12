import 'package:material_ui/material_ui.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

import '../state/workspace.dart';
import 'query_field.dart';

/// A filter edited as rules, as Notion does: a chip per rule, each opening
/// a popover with its operator and values, changes applied as they are
/// made; "+ Filter" adds one. Rules that mix AND and OR, or groups, show
/// as one chip opening the full list (Where / And / Or, rule groups).
/// What rules can't say is edited as text, in the search syntax.
class FilterBar extends StatefulWidget {
  const FilterBar({super.key, required this.filter, required this.onChange});

  /// The filter, in the search syntax ([Project.parseQuery]).
  final String filter;
  final ValueChanged<String> onChange;

  @override
  State<FilterBar> createState() => _FilterBarState();
}

class _FilterBarState extends State<FilterBar> {
  bool _asText = false;
  late final _text = QueryController(() => WorkspaceScope.read(context).project, text: widget.filter);

  @override
  void didUpdateWidget(FilterBar old) {
    super.didUpdateWidget(old);
    if (old.filter != widget.filter && _text.text != widget.filter) _text.text = widget.filter;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _write(QueryGroup g) {
    final q = g.toQuery();
    if (q != widget.filter) widget.onChange(q);
  }

  /// Opens rule [index] of [group] (the bar's rules) in its popover.
  Future<void> _openRule(BuildContext anchor, QueryGroup group, QueryRule rule) => showPopover(
    anchor,
    width: 340,
    (_) => RulePopover(
      rule: rule,
      onChanged: () => _write(group),
      onDelete: () {
        group.items.remove(rule);
        _write(group);
        Navigator.pop(anchor);
      },
    ),
  );

  Future<void> _openRules(BuildContext anchor, QueryGroup group) => showPopover(
    anchor,
    width: 640,
    (_) => RulesPopover(group: group, onChanged: () => _write(group)),
  );

  Future<void> _add(BuildContext anchor, QueryGroup group) async {
    final picked = await showPopover<String>(anchor, width: 280, (_) => const PropertyPicker(advanced: true));
    if (picked == null || !anchor.mounted) return;
    if (picked == PropertyPicker.advancedChoice) {
      if (group.items.isEmpty) group.items.add(QueryRule('status', RuleOp.isAnyOf));
      await _openRules(anchor, group);
      return;
    }
    final project = WorkspaceScope.read(anchor).project;
    final rule = QueryRule(picked, project.ruleOps(picked).first);
    group.items.add(rule);
    await _openRule(anchor, group, rule);
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final group = ws.project.queryRules(widget.filter);
    final toggle = IconButton(
      tooltip: _asText ? 'Edit the filter as rules' : 'Edit the filter as text (the search syntax)',
      iconSize: 16,
      visualDensity: VisualDensity.compact,
      onPressed: group == null ? null : () => setState(() => _asText = !_asText),
      icon: Icon(_asText || group == null ? Icons.filter_list_rounded : Icons.code_rounded),
    );
    if (_asText || group == null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 460,
            child: QueryField(
              controller: _text,
              dense: true,
              prefixIcon: Icons.filter_alt_outlined,
              hint: 'status:open,leaning (priority:P1 OR #urgent) -#draft',
              onSubmitted: (t) => widget.onChange(t.trim()),
            ),
          ),
          if (group == null && widget.filter.isNotEmpty)
            Tooltip(
              message: 'Rules can\'t show this filter (groups within groups, or AND and OR mixed at one level)',
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(Icons.info_outline_rounded, size: 16, color: scheme.onSurfaceVariant),
              ),
            ),
          toggle,
        ],
      );
    }
    final chips = <Widget>[
      if (group.simple)
        for (final i in group.items)
          if (i is QueryRule)
            Builder(
              builder: (anchor) => _Chip(
                label: ruleLabel(ws.project, i),
                active: true,
                onTap: () => _openRule(anchor, group, i),
              ),
            ),
      if (!group.simple)
        Builder(
          builder: (anchor) => _Chip(
            icon: Icons.filter_list_rounded,
            label: '${group.rules.length} rule${group.rules.length == 1 ? '' : 's'}',
            active: true,
            onTap: () => _openRules(anchor, group),
          ),
        ),
      Builder(
        builder: (anchor) => _Chip(
          icon: Icons.add_rounded,
          label: 'Filter',
          onTap: () => _add(anchor, group),
        ),
      ),
    ];
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [...chips, toggle],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.onTap, this.icon, this.active = false});
  final String label;
  final IconData? icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = active ? scheme.primary : scheme.onSurfaceVariant;
    return Material(
      color: active ? scheme.primary.withValues(alpha: 0.12) : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: active ? scheme.primary.withValues(alpha: 0.4) : scheme.outlineVariant),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 15, color: color), const SizedBox(width: 4)],
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: color)),
              ),
              if (active && icon == null) Icon(Icons.arrow_drop_down_rounded, size: 16, color: color),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------- popovers

/// Shows [builder] in a box under [anchor], closed by a click elsewhere or
/// Esc; returns what it was popped with.
Future<T?> showPopover<T>(BuildContext anchor, WidgetBuilder builder, {double width = 320}) {
  final box = anchor.findRenderObject()! as RenderBox;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  final ws = WorkspaceScope.read(anchor);
  return showGeneralDialog<T>(
    context: anchor,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.transparent,
    transitionDuration: Duration.zero,
    pageBuilder: (context, _, _) {
      final screen = MediaQuery.sizeOf(context);
      final left = rect.left.clamp(8.0, (screen.width - width - 8).clamp(8.0, double.infinity));
      final below = screen.height - rect.bottom - 12;
      return Stack(
        children: [
          Positioned(
            left: left,
            top: rect.bottom + 4,
            width: width,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: below.clamp(200.0, 620.0)),
              child: Material(
                elevation: 6,
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: WorkspaceScope(workspace: ws, child: Builder(builder: builder)),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// What a property is called in a filter.
String filterPropertyName(Project p, String key) => switch (key) {
  'text' => 'Text',
  'in' => 'Folder',
  'kind' => 'Kind',
  'tags' || 'tag' => 'Tags',
  _ => p.propertyName(key),
};

IconData filterPropertyIcon(Project p, String key) => switch (key) {
  'text' => Icons.notes_rounded,
  'title' => Icons.title_rounded,
  'status' => Icons.flag_outlined,
  'type' => Icons.category_outlined,
  'tags' || 'tag' => Icons.sell_outlined,
  'in' || 'folder' => Icons.folder_outlined,
  'kind' => Icons.widgets_outlined,
  'created' || 'updated' => Icons.schedule_rounded,
  _ => switch (p.schema.fields[key]?.kind) {
    FieldKind.choice => Icons.arrow_drop_down_circle_outlined,
    FieldKind.choices => Icons.checklist_rounded,
    FieldKind.number => Icons.tag_rounded,
    FieldKind.date => Icons.event_outlined,
    FieldKind.checkbox => Icons.check_box_outlined,
    FieldKind.link => Icons.link_rounded,
    _ => Icons.short_text_rounded,
  },
};

/// What [op] says, for property [key] ("is", "is after"...).
String opLabel(Project p, String key, RuleOp op) {
  final dates = key == 'created' || key == 'updated' || p.schema.fields[key]?.kind == FieldKind.date;
  return switch (op) {
    RuleOp.isAnyOf => 'is',
    RuleOp.isNoneOf => 'is not',
    RuleOp.empty => 'is empty',
    RuleOp.notEmpty => 'is not empty',
    RuleOp.gt => dates ? 'is after' : '>',
    RuleOp.gte => dates ? 'is on or after' : '≥',
    RuleOp.lt => dates ? 'is before' : '<',
    RuleOp.lte => dates ? 'is on or before' : '≤',
    RuleOp.contains => 'contains',
    RuleOp.notContains => 'does not contain',
    RuleOp.inFolder => 'is inside',
  };
}

/// A rule in words: "Status: Open, Leaning", "Priority is empty".
String ruleLabel(Project p, QueryRule r) {
  final name = filterPropertyName(p, r.key);
  final known = {for (final v in p.queryValues(r.key)) v.v: v.label};
  final values = r.values.map((v) => known[v] ?? v).join(', ');
  if (r.op.needsValues && r.values.isEmpty) return name;
  return switch (r.op) {
    RuleOp.isAnyOf || RuleOp.contains || RuleOp.inFolder => '$name: $values',
    RuleOp.empty || RuleOp.notEmpty => '$name ${opLabel(p, r.key, r.op)}',
    _ => '$name ${opLabel(p, r.key, r.op)} $values',
  };
}

/// Picks a property to filter on, with a search box; pops its key (or
/// [advancedChoice]).
class PropertyPicker extends StatefulWidget {
  const PropertyPicker({super.key, this.advanced = false});

  /// Offers "Add an advanced filter" at the end.
  final bool advanced;
  static const advancedChoice = '\u0001advanced';

  @override
  State<PropertyPicker> createState() => _PropertyPickerState();
}

class _PropertyPickerState extends State<PropertyPicker> {
  String _find = '';

  @override
  Widget build(BuildContext context) {
    final p = WorkspaceScope.of(context).project;
    final scheme = Theme.of(context).colorScheme;
    final keys = [
      'text',
      for (final k in p.queryKeys()) k.key == 'tag' ? 'tags' : k.key,
    ].where((k) => filterPropertyName(p, k).toLowerCase().contains(_find.toLowerCase())).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            autofocus: true,
            style: const TextStyle(fontSize: 13),
            decoration: const InputDecoration(isDense: true, hintText: 'Filter by…'),
            onChanged: (v) => setState(() => _find = v),
            onSubmitted: (_) {
              if (keys.isNotEmpty) Navigator.pop(context, keys.first);
            },
          ),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 6),
            children: [
              for (final k in keys)
                ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  leading: Icon(filterPropertyIcon(p, k), size: 18),
                  title: Text(filterPropertyName(p, k), style: const TextStyle(fontSize: 13)),
                  onTap: () => Navigator.pop(context, k),
                ),
              if (widget.advanced) ...[
                const Divider(height: 8),
                ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  leading: Icon(Icons.add_rounded, size: 18, color: scheme.onSurfaceVariant),
                  title: Text('Add an advanced filter', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                  subtitle: Text('rules joined by And or Or, in groups', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                  onTap: () => Navigator.pop(context, PropertyPicker.advancedChoice),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// One rule: its operator, and its values to tick (with a search box) or
/// to type. Every change is applied at once ([onChanged]).
class RulePopover extends StatefulWidget {
  const RulePopover({super.key, required this.rule, required this.onChanged, this.onDelete, this.header = true});
  final QueryRule rule;
  final VoidCallback onChanged;
  final VoidCallback? onDelete;
  final bool header;

  @override
  State<RulePopover> createState() => _RulePopoverState();
}

class _RulePopoverState extends State<RulePopover> {
  String _find = '';

  /// Whether its values are picked from a list (set as it is built, so a
  /// closing popover knows without its context).
  bool _picking = false;
  late final _value = TextEditingController(text: widget.rule.values.join(widget.rule.key == 'text' ? ' ' : ', '));

  @override
  void dispose() {
    _commitText();
    _value.dispose();
    super.dispose();
  }

  /// A typed value, applied when it is submitted or the popover closes.
  void _commitText() {
    final r = widget.rule;
    if (_picking) return;
    final text = _value.text.trim();
    final next = text.isEmpty
        ? <String>[]
        : r.key == 'text' || r.key == 'title' || r.op.index >= RuleOp.gt.index
        ? [text]
        : [for (final v in text.split(',')) if (v.trim().isNotEmpty) v.trim()];
    if (next.join('\u0000') == r.values.join('\u0000')) return;
    r.values
      ..clear()
      ..addAll(next);
    widget.onChanged();
  }

  /// Whether its values are picked from a list rather than typed.
  bool _picks(Project p) {
    final op = widget.rule.op;
    return (op == RuleOp.isAnyOf || op == RuleOp.isNoneOf || op == RuleOp.inFolder) && p.queryValues(widget.rule.key).isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final p = WorkspaceScope.of(context).project;
    final scheme = Theme.of(context).colorScheme;
    final r = widget.rule;
    final ops = p.ruleOps(r.key);
    final picks = _picking = _picks(p);
    final values = picks
        ? p.queryValues(r.key).where((v) => '${v.v} ${v.label}'.toLowerCase().contains(_find.toLowerCase())).toList()
        : const <({String v, String label, String? detail})>[];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.header)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 4, 0),
            child: Row(
              children: [
                Icon(filterPropertyIcon(p, r.key), size: 16, color: scheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Text(filterPropertyName(p, r.key), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(width: 6),
                if (ops.length > 1)
                  DropdownButton<RuleOp>(
                    value: r.op,
                    isDense: true,
                    underline: const SizedBox.shrink(),
                    style: TextStyle(fontSize: 13, color: scheme.primary),
                    items: [for (final o in ops) DropdownMenuItem(value: o, child: Text(opLabel(p, r.key, o)))],
                    onChanged: (o) {
                      if (o == null) return;
                      _commitText();
                      setState(() => r.op = o);
                      if (!o.needsValues || r.values.isNotEmpty) widget.onChanged();
                    },
                  )
                else
                  Text(opLabel(p, r.key, r.op), style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                const Spacer(),
                if (widget.onDelete != null)
                  IconButton(
                    tooltip: 'Delete this rule',
                    iconSize: 16,
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onDelete,
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
              ],
            ),
          ),
        if (r.op.needsValues && picks) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
            child: TextField(
              autofocus: true,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: r.op == RuleOp.inFolder ? 'Choose a folder' : 'Choose one or more',
              ),
              onChanged: (v) => setState(() => _find = v),
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 6),
              children: [
                for (final (i, v) in values.indexed) ...[
                  // Tags come by group (their detail): head each group.
                  if (r.key == 'tags' && p.tagGroups.isNotEmpty && (i == 0 || values[i - 1].detail != v.detail))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 10, 2),
                      child: Text(
                        v.detail == 'tag' ? 'Other tags' : v.detail ?? '',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                      ),
                    ),
                  InkWell(
                    onTap: () {
                      setState(() {
                        if (r.op == RuleOp.inFolder) {
                          r.values
                            ..clear()
                            ..add(v.v);
                        } else if (!r.values.remove(v.v)) {
                          r.values.add(v.v);
                        }
                      });
                      widget.onChanged();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 28,
                            child: r.op == RuleOp.inFolder
                                ? Icon(
                                    r.values.contains(v.v) ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                                    size: 18,
                                    color: scheme.primary,
                                  )
                                : Icon(
                                    r.values.contains(v.v) ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                                    size: 18,
                                    color: r.values.contains(v.v) ? scheme.primary : scheme.onSurfaceVariant,
                                  ),
                          ),
                          Flexible(child: _ValuePill(label: v.label, color: queryValueColor(p, r.key, v.v, scheme))),
                          if (v.detail != null && r.key == 'status') ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                v.detail!,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ] else if (r.op.needsValues)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: TextField(
              controller: _value,
              autofocus: true,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: switch (r.op) {
                  RuleOp.contains || RuleOp.notContains => 'Words',
                  _ when r.key == 'created' || r.key == 'updated' || p.schema.fields[r.key]?.kind == FieldKind.date => 'YYYY-MM-DD',
                  RuleOp.isAnyOf || RuleOp.isNoneOf => 'A value (several: a, b)',
                  _ => 'A value',
                },
              ),
              onSubmitted: (_) => _commitText(),
            ),
          )
        else
          const SizedBox(height: 10),
      ],
    );
  }
}

class _ValuePill extends StatelessWidget {
  const _ValuePill({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(5),
      border: Border.all(color: color.withValues(alpha: 0.45)),
    ),
    child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: color)),
  );
}

/// Every rule of a filter, as Notion's advanced filter shows them: "Where",
/// then And or Or (one choice per level), each rule's property, operator
/// and values, groups of rules in a box; add a rule or a group, or delete
/// the filter.
class RulesPopover extends StatefulWidget {
  const RulesPopover({super.key, required this.group, required this.onChanged});
  final QueryGroup group;
  final VoidCallback onChanged;

  @override
  State<RulesPopover> createState() => _RulesPopoverState();
}

class _RulesPopoverState extends State<RulesPopover> {
  void _changed() {
    setState(() {});
    widget.onChanged();
  }

  Widget _join(QueryGroup g, int index) {
    final scheme = Theme.of(context).colorScheme;
    final style = TextStyle(fontSize: 13, color: scheme.onSurfaceVariant);
    if (index == 0) return SizedBox(width: 72, child: Text('Where', style: style));
    if (index > 1) return SizedBox(width: 72, child: Text(g.any ? 'Or' : 'And', style: style));
    return SizedBox(
      width: 72,
      child: DropdownButton<bool>(
        value: g.any,
        isDense: true,
        underline: const SizedBox.shrink(),
        style: TextStyle(fontSize: 13, color: scheme.primary),
        items: const [DropdownMenuItem(value: false, child: Text('And')), DropdownMenuItem(value: true, child: Text('Or'))],
        onChanged: (v) {
          if (v == null) return;
          g.any = v;
          _changed();
        },
      ),
    );
  }

  Widget _ruleRow(Project p, QueryGroup parent, QueryRule r, int index, {required bool top}) {
    final scheme = Theme.of(context).colorScheme;
    final ops = p.ruleOps(r.key);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          _join(parent, index),
          Builder(
            builder: (anchor) => _Cell(
              icon: filterPropertyIcon(p, r.key),
              label: filterPropertyName(p, r.key),
              onTap: () async {
                final key = await showPopover<String>(anchor, width: 260, (_) => const PropertyPicker());
                if (key == null || key == r.key) return;
                r
                  ..key = key
                  ..op = p.ruleOps(key).first
                  ..values.clear();
                _changed();
              },
            ),
          ),
          const SizedBox(width: 6),
          DropdownButton<RuleOp>(
            value: r.op,
            isDense: true,
            underline: const SizedBox.shrink(),
            style: TextStyle(fontSize: 13, color: scheme.onSurface),
            items: [for (final o in ops) DropdownMenuItem(value: o, child: Text(opLabel(p, r.key, o)))],
            onChanged: (o) {
              if (o == null) return;
              r.op = o;
              _changed();
            },
          ),
          const SizedBox(width: 6),
          if (r.op.needsValues)
            Expanded(
              child: Builder(
                builder: (anchor) => _Cell(
                  label: r.values.isEmpty
                      ? 'Choose…'
                      : () {
                          final known = {for (final v in p.queryValues(r.key)) v.v: v.label};
                          return r.values.map((v) => known[v] ?? v).join(', ');
                        }(),
                  muted: r.values.isEmpty,
                  onTap: () async {
                    await showPopover(anchor, width: 320, (_) => RulePopover(rule: r, header: false, onChanged: _changed));
                    if (mounted) setState(() {});
                  },
                ),
              ),
            )
          else
            const Spacer(),
          PopupMenuButton<String>(
            tooltip: 'More',
            iconSize: 16,
            icon: const Icon(Icons.more_horiz_rounded),
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'delete', height: 34, child: Text('Delete rule')),
              if (top) const PopupMenuItem(value: 'group', height: 34, child: Text('Turn into a group')),
            ],
            onSelected: (v) {
              final at = parent.items.indexOf(r);
              if (v == 'delete') {
                parent.items.removeAt(at);
              } else {
                parent.items[at] = QueryGroup(any: !parent.any, items: [r]);
              }
              _changed();
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = WorkspaceScope.of(context).project;
    final scheme = Theme.of(context).colorScheme;
    final g = widget.group;
    TextButton add(String label, VoidCallback onPressed, {IconData icon = Icons.add_rounded}) => TextButton.icon(
      style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant, visualDensity: VisualDensity.compact),
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 13)),
    );
    QueryRule fresh() => QueryRule('status', RuleOp.isAnyOf);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, item) in g.items.indexed)
            switch (item) {
              QueryRule() => _ruleRow(p, g, item, i, top: true),
              QueryGroup() => Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(padding: const EdgeInsets.only(top: 12), child: _join(g, i)),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(10, 4, 0, 4),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final (j, r) in item.items.indexed)
                              if (r is QueryRule) _ruleRow(p, item, r, j, top: false),
                            Row(
                              children: [
                                add('Add rule', () {
                                  item.items.add(fresh());
                                  _changed();
                                }),
                                const Spacer(),
                                IconButton(
                                  tooltip: 'Delete this group',
                                  iconSize: 16,
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () {
                                    g.items.remove(item);
                                    _changed();
                                  },
                                  icon: const Icon(Icons.delete_outline_rounded),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            },
          const SizedBox(height: 4),
          Row(
            children: [
              add('Add rule', () {
                g.items.add(fresh());
                _changed();
              }),
              add('Add rule group', () {
                g.items.add(QueryGroup(any: !g.any, items: [fresh()]));
                _changed();
              }, icon: Icons.add_box_outlined),
            ],
          ),
          const Divider(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: add('Delete filter', () {
              g.items.clear();
              widget.onChanged();
              Navigator.pop(context);
            }, icon: Icons.delete_outline_rounded),
          ),
        ],
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.label, required this.onTap, this.icon, this.muted = false});
  final String label;
  final IconData? icon;
  final bool muted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[Icon(icon, size: 15, color: scheme.onSurfaceVariant), const SizedBox(width: 6)],
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: muted ? scheme.onSurfaceVariant : scheme.onSurface),
              ),
            ),
            Icon(Icons.arrow_drop_down_rounded, size: 16, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}
