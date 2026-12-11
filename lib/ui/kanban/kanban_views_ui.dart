part of 'kanban_screen.dart';

/// A card dragged inside a view: where it comes from, so the move knows
/// which value it leaves.
class _CardDrag {
  const _CardDrag(this.id, this.group, this.lane);
  final String id;
  final String group;
  final String lane;
}

/// A copy of [view] to change; the Kanban's own columns (no view yet) get
/// an id, becoming a view.
KanbanView _editable(KanbanView view) =>
    view.id.isEmpty ? (KanbanView.fromJson(view.toJson()..['id'] = 'v${newId(5)}')) : KanbanView.fromJson(view.toJson());

void _saveView(BuildContext context, String kanbanId, KanbanView view, {String label = 'Change view'}) {
  final ws = WorkspaceScope.read(context);
  ws.kanbanViews[kanbanId] = view.id;
  ws.mutate(label: label, (p) => p.saveKanbanView(kanbanId, view, keepColumns: false));
}

/// Moves a dropped card in a view: one dragged within it leaves its group
/// and lane for the ones it lands in; one dragged in from elsewhere (the
/// tree, a plain column) joins the Kanban first if the view shows only
/// its cards.
void _dropInView(
  BuildContext context,
  String kanbanId,
  Kanban kanban,
  KanbanView view,
  Object data, {
  required String group,
  required String lane,
  String? before,
}) {
  final ws = WorkspaceScope.read(context);
  final (id, fromGroup, fromLane) = switch (data) {
    _CardDrag d => (d.id, d.group, d.lane),
    final String s => (s, null, null),
    _ => (null, null, null),
  };
  if (id == null || id == kanbanId || id == before) return;
  ws.mutate(label: 'Move card', (p) {
    if (fromGroup == null && view.group != null && view.source == KanbanSource.board && kanban.columnOf(id) == null) {
      p.placeOnKanban(kanbanId, id);
    }
    p.moveInView(
      kanbanId,
      view.id.isEmpty ? null : view.id,
      id,
      fromGroup: fromGroup,
      toGroup: group,
      fromLane: view.subgroup == null ? null : fromLane,
      toLane: view.subgroup == null ? null : lane,
      before: before,
    );
  });
}

// ------------------------------------------------------------------ tabs

/// The views of a Kanban as tabs, with a button to add one.
class _ViewTabs extends StatelessWidget {
  const _ViewTabs({required this.kanbanId, required this.kanban, required this.current, required this.onSelect});
  final String kanbanId;
  final Kanban kanban;
  final KanbanView current;
  final void Function(String id) onSelect;

  static IconData layoutIcon(KanbanLayout l) => switch (l) {
    KanbanLayout.board => Icons.view_kanban_outlined,
    KanbanLayout.table => Icons.table_chart_outlined,
    KanbanLayout.list => Icons.view_list_outlined,
  };

  Future<void> _add(BuildContext context, KanbanLayout layout) async {
    final ws = WorkspaceScope.read(context);
    final name = await promptText(
      context,
      title: 'New ${layout.name} view',
      initial: switch (layout) {
        KanbanLayout.board => 'Board',
        KanbanLayout.table => 'Table',
        KanbanLayout.list => 'List',
      },
      action: 'Create',
    );
    if (name == null || name.trim().isEmpty || !context.mounted) return;
    // A new view starts as the one shown, laid out its own way.
    final view = _editable(current);
    final fresh = KanbanView.fromJson(view.toJson()
      ..['id'] = 'v${newId(5)}'
      ..['name'] = name.trim()
      ..['layout'] = layout.name
      ..remove('order'));
    ws.kanbanViews[kanbanId] = fresh.id;
    ws.mutate(label: 'New view', (p) {
      // The columns as they are stay a view of their own.
      if (current.id.isEmpty) p.saveKanbanView(kanbanId, view, keepColumns: false);
      p.saveKanbanView(kanbanId, fresh, keepColumns: false);
    });
  }

  Future<void> _menu(BuildContext context, KanbanView view, Offset at) async {
    final ws = WorkspaceScope.read(context);
    final choice = await menuAt(context, at, [
      const PopupMenuItem(value: 'rename', height: 34, child: Text('Rename')),
      const PopupMenuItem(value: 'duplicate', height: 34, child: Text('Duplicate')),
      if (kanban.views.length > 1) ...[
        const PopupMenuItem(value: 'left', height: 34, child: Text('Move left')),
        const PopupMenuItem(value: 'right', height: 34, child: Text('Move right')),
        const PopupMenuItem(value: 'delete', height: 34, child: Text('Delete view')),
      ],
    ]);
    if (!context.mounted) return;
    switch (choice) {
      case 'rename':
        final name = await promptText(context, title: 'Rename view', initial: view.name, action: 'Rename');
        if (name == null || name.trim().isEmpty || !context.mounted) return;
        _saveView(context, kanbanId, _editable(view)..name = name.trim(), label: 'Rename view');
      case 'duplicate':
        final copy = KanbanView.fromJson(_editable(view).toJson()
          ..['id'] = 'v${newId(5)}'
          ..['name'] = '${view.name} copy');
        if (view.id.isEmpty) _saveView(context, kanbanId, _editable(view));
        _saveView(context, kanbanId, copy, label: 'Duplicate view');
      case 'left' || 'right':
        final ids = [for (final v in kanban.views) v.id];
        final i = ids.indexOf(view.id), j = choice == 'left' ? i - 1 : i + 1;
        if (i < 0 || j < 0 || j >= ids.length) return;
        ids[i] = ids[j];
        ids[j] = view.id;
        ws.mutate(label: 'Move view', (p) => p.reorderKanbanViews(kanbanId, ids));
      case 'delete':
        ws.kanbanViews.remove(kanbanId);
        ws.mutate(label: 'Delete view', (p) => p.deleteKanbanView(kanbanId, view.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final views = kanban.views.isEmpty ? [current] : kanban.views;
    return SizedBox(
      height: 34,
      child: Row(
        children: [
          Flexible(
            child: ListView(
              scrollDirection: Axis.horizontal,
              shrinkWrap: true,
              children: [
                for (final v in views)
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: GestureDetector(
                      onSecondaryTapUp: (d) => _menu(context, v, d.globalPosition),
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: v.id == current.id ? scheme.onSurface : scheme.onSurfaceVariant,
                          backgroundColor: v.id == current.id ? scheme.secondaryContainer : null,
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => onSelect(v.id),
                        onLongPress: () => _menu(context, v, Offset.zero),
                        icon: Icon(layoutIcon(v.layout), size: 16),
                        label: Text(v.name, style: TextStyle(fontWeight: v.id == current.id ? FontWeight.w600 : FontWeight.w400)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          PopupMenuButton<KanbanLayout>(
            tooltip: 'Add a view',
            iconSize: 18,
            icon: const Icon(Icons.add_rounded),
            onSelected: (l) => _add(context, l),
            itemBuilder: (_) => [
              for (final l in KanbanLayout.values)
                PopupMenuItem(
                  value: l,
                  height: 34,
                  child: Row(
                    children: [
                      Icon(layoutIcon(l), size: 16),
                      const SizedBox(width: 10),
                      Text(switch (l) {
                        KanbanLayout.board => 'Board: columns of cards',
                        KanbanLayout.table => 'Table: a row per document',
                        KanbanLayout.list => 'List: compact rows',
                      }),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// --------------------------------------------------------------- toolbar

/// How the view shown is made: its filter, groups, order, what cards show,
/// where they come from, its layout.
class _ViewBar extends StatelessWidget {
  const _ViewBar({required this.kanbanId, required this.kanban, required this.view});
  final String kanbanId;
  final Kanban kanban;
  final KanbanView view;

  void _change(BuildContext context, void Function(KanbanView v) edit) {
    final v = _editable(view);
    edit(v);
    _saveView(context, kanbanId, v);
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final project = ws.project;
    final properties = project.viewProperties;
    String name(String? key, String none) => key == null ? none : project.propertyName(key);

    PopupMenuItem<String> item(String value, String label, {bool checked = false}) => PopupMenuItem(
      value: value,
      height: 32,
      child: Row(
        children: [
          SizedBox(width: 22, child: checked ? const Icon(Icons.check_rounded, size: 16) : null),
          Text(label),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _FilterBar(kanbanId: kanbanId, view: view, onChange: (f) => _change(context, (v) => v.filter = f)),
          const SizedBox(width: 6),
          PopupMenuButton<String>(
            tooltip: 'Group by',
            onSelected: (k) => _change(context, (v) {
              v.group = k.isEmpty ? null : k;
              v.hidden.clear();
              if (v.subgroup == v.group) v.subgroup = null;
            }),
            itemBuilder: (_) => [
              item('', 'The Kanban\'s columns', checked: view.group == null),
              const PopupMenuDivider(),
              for (final k in properties) item(k, project.propertyName(k), checked: view.group == k),
            ],
            child: _Pill(icon: Icons.view_column_outlined, label: 'Group: ${name(view.group, 'columns')}'),
          ),
          PopupMenuButton<String>(
            tooltip: view.layout == KanbanLayout.board ? 'Swimlanes' : 'Sub-group',
            onSelected: (k) => _change(context, (v) => v.subgroup = k.isEmpty ? null : k),
            itemBuilder: (_) => [
              item('', 'None', checked: view.subgroup == null),
              const PopupMenuDivider(),
              for (final k in properties)
                if (k != view.group) item(k, project.propertyName(k), checked: view.subgroup == k),
            ],
            child: _Pill(
              icon: Icons.table_rows_outlined,
              label: view.subgroup == null
                  ? (view.layout == KanbanLayout.board ? 'No swimlanes' : 'No sub-group')
                  : '${view.layout == KanbanLayout.board ? 'Lanes' : 'Sub-group'}: ${name(view.subgroup, '')}',
            ),
          ),
          _SortButton(view: view, onChange: (sort) => _change(context, (v) {
            v.sort
              ..clear()
              ..addAll(sort);
          })),
          PopupMenuButton<String>(
            tooltip: 'What the cards show',
            onSelected: (k) => _change(context, (v) => v.properties.contains(k) ? v.properties.remove(k) : v.properties.add(k)),
            itemBuilder: (_) => [
              for (final k in [...properties, 'created', 'updated'])
                item(k, project.propertyName(k), checked: view.properties.contains(k)),
            ],
            child: _Pill(
              icon: Icons.tune_rounded,
              label: view.properties.isEmpty ? 'Properties' : 'Properties: ${view.properties.length}',
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Options',
            onSelected: (k) => _change(context, (v) {
              switch (k) {
                case 'board' || 'scope':
                  v.source = KanbanSource.parse(k);
                case 'empty':
                  v.hideEmpty = !v.hideEmpty;
                case 'unhide':
                  v.hidden.clear();
                case final l:
                  v.layout = KanbanLayout.parse(l.substring(1));
              }
            }),
            itemBuilder: (_) => [
              item('board', 'Show the cards on this Kanban', checked: view.source == KanbanSource.board),
              item('scope', 'Show every document in its scope', checked: view.source == KanbanSource.scope),
              const PopupMenuDivider(),
              item('empty', 'Hide empty groups', checked: view.hideEmpty),
              if (view.hidden.isNotEmpty) item('unhide', 'Show the ${view.hidden.length} hidden group(s)'),
              const PopupMenuDivider(),
              for (final l in KanbanLayout.values) item('=${l.name}', 'As a ${l.name}', checked: view.layout == l),
            ],
            child: const _Pill(icon: Icons.more_horiz_rounded, label: 'View'),
          ),
        ],
      ),
    );
  }
}

/// The sort keys of a view, in a menu: pick a property to sort by it
/// (again to turn it round, a third time to drop it).
class _SortButton extends StatelessWidget {
  const _SortButton({required this.view, required this.onChange});
  final KanbanView view;
  final void Function(List<KanbanSort> sort) onChange;

  @override
  Widget build(BuildContext context) {
    final project = WorkspaceScope.of(context).project;
    final keys = ['title', ...project.viewProperties, 'created', 'updated'];
    String label(KanbanSort s) => '${project.propertyName(s.key)} ${s.descending ? '↓' : '↑'}';
    return PopupMenuButton<String>(
      tooltip: 'Sort: pick a property; again to turn it round, a third time to drop it',
      onSelected: (k) {
        final sort = [...view.sort];
        if (k.isEmpty) return onChange(const []);
        final i = sort.indexWhere((s) => s.key == k);
        if (i < 0) {
          sort.add(KanbanSort(k));
        } else if (!sort[i].descending) {
          sort[i] = KanbanSort(k, descending: true);
        } else {
          sort.removeAt(i);
        }
        onChange(sort);
      },
      itemBuilder: (_) => [
        PopupMenuItem(value: '', height: 32, child: Text(view.sort.isEmpty ? '✓ By hand (drag to order)' : 'By hand (drag to order)')),
        const PopupMenuDivider(),
        for (final k in keys)
          PopupMenuItem(
            value: k,
            height: 32,
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: switch (view.sort.where((s) => s.key == k).firstOrNull) {
                    null => null,
                    final s => Icon(s.descending ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded, size: 15),
                  },
                ),
                Text(project.propertyName(k)),
              ],
            ),
          ),
      ],
      child: _Pill(
        icon: Icons.sort_rounded,
        label: view.sort.isEmpty ? 'By hand' : 'Sort: ${view.sort.map(label).join(', ')}',
      ),
    );
  }
}

// ---------------------------------------------------------------- filter

/// A piece of a filter, as the search syntax writes it.
typedef _Token = ({String raw, bool not, String? key, String value});

final _tokenRe = RegExp(r'(-?)(?:([a-z][a-z0-9-]*):(?:"([^"]*)"|(\S+))|#(\S+)|"([^"]+)"|(\S+))');

List<_Token> _tokens(String filter) => [
  for (final m in _tokenRe.allMatches(filter))
    (
      raw: m[0]!,
      not: m[1] == '-',
      key: m[5] != null ? 'tags' : m[2],
      value: m[3] ?? m[4] ?? m[5] ?? m[6] ?? m[7] ?? '',
    ),
];

/// A filter piece in words: "Build state is Planned or Building".
String _tokenLabel(Project project, _Token t) {
  final key = t.key == 'tag' ? 'tags' : t.key;
  if (key == null) return t.not ? 'without "${t.value}"' : '"${t.value}"';
  if (key == 'in') return 'in ${project.resolveFolder(t.value)?.title ?? t.value}';
  if (key == 'kind') return '${t.not ? 'not ' : ''}${t.value}s';
  if (key == 'title') return 'title ${t.not ? 'lacks' : 'has'} "${t.value}"';
  final name = project.propertyName(key);
  String show(String v) => switch (key) {
    'tags' => '#$v',
    'status' => project.schema.types.values.expand((x) => x.statuses).where((s) => s.value == v).firstOrNull?.name ?? v,
    'type' => project.schema.type(v)?.name ?? v,
    _ => project.schema.fields[key]?.option(v)?.name ?? project.artifact(v)?.title ?? v,
  };
  final v = t.value;
  final low = v.toLowerCase();
  if (low == 'none') return t.not ? '$name is set' : '$name is empty';
  if (low == 'any') return '$name is set';
  if (RegExp(r'^(>=|<=|>|<)').firstMatch(v) case final m?) {
    final op = switch (m[1]) { '>=' => '≥', '<=' => '≤', final o => o! };
    return '$name $op ${v.substring(m[1]!.length)}';
  }
  final values = v.split(',').where((x) => x.isNotEmpty).map(show).join(' or ');
  return '$name ${t.not ? 'is not' : 'is'} $values';
}

/// A view's filter as chips, each a condition to change or take off, and
/// a way to add one or to write the whole of it as text.
class _FilterBar extends StatefulWidget {
  const _FilterBar({required this.kanbanId, required this.view, required this.onChange});
  final String kanbanId;
  final KanbanView view;
  final void Function(String filter) onChange;

  @override
  State<_FilterBar> createState() => _FilterBarState();
}

class _FilterBarState extends State<_FilterBar> {
  bool _asText = false;
  late final _text = TextEditingController(text: widget.view.filter);

  @override
  void didUpdateWidget(_FilterBar old) {
    super.didUpdateWidget(old);
    if (old.view.filter != widget.view.filter && _text.text != widget.view.filter) _text.text = widget.view.filter;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _set(List<_Token> tokens) => widget.onChange(tokens.map((t) => t.raw).join(' '));

  Future<void> _edit(_Token? token, List<_Token> tokens) async {
    final raw = await showDialog<String>(
      context: context,
      builder: (dialogContext) => WorkspaceScope(
        workspace: WorkspaceScope.read(context),
        child: _ConditionDialog(token: token),
      ),
    );
    if (raw == null) return;
    final next = [...tokens];
    final at = token == null ? -1 : next.indexOf(token);
    final parsed = _tokens(raw);
    if (at >= 0) {
      next.replaceRange(at, at + 1, parsed);
    } else {
      next.addAll(parsed);
    }
    _set(next);
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final tokens = _tokens(widget.view.filter);
    final toggle = IconButton(
      tooltip: _asText ? 'Edit the filter as conditions' : 'Edit the filter as text (the search syntax)',
      iconSize: 16,
      visualDensity: VisualDensity.compact,
      onPressed: () => setState(() => _asText = !_asText),
      icon: Icon(_asText ? Icons.filter_list_rounded : Icons.code_rounded),
    );
    // OR and groups don't read as a row of conditions: shown as text.
    final grouped = RegExp(r'(^|\s)OR(\s|$)|[()]').hasMatch(widget.view.filter.replaceAll(RegExp(r'"[^"]*"'), ''));
    if (_asText || grouped) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 420,
            height: 32,
            child: TextField(
              controller: _text,
              style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace'),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'build-state:planned,building estimate:>3 -#draft',
                prefixIcon: const Icon(Icons.filter_alt_outlined, size: 16),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
              onSubmitted: (t) => widget.onChange(t.trim()),
            ),
          ),
          toggle,
        ],
      );
    }
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(Icons.filter_alt_outlined, size: 16, color: scheme.onSurfaceVariant),
        for (final t in tokens)
          InputChip(
            label: Text(_tokenLabel(ws.project, t), style: const TextStyle(fontSize: 12)),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onPressed: () => _edit(t, tokens),
            onDeleted: () => _set([...tokens]..remove(t)),
          ),
        ActionChip(
          avatar: const Icon(Icons.add_rounded, size: 16),
          label: Text(tokens.isEmpty ? 'Filter' : 'Add', style: const TextStyle(fontSize: 12)),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onPressed: () => _edit(null, tokens),
        ),
        toggle,
      ],
    );
  }
}

/// The kinds of test a condition makes, as the dialog offers them.
enum _Op { anyOf, noneOf, isSet, isEmpty, equals, notEquals, greater, atLeast, less, atMost, contains, lacks }

/// Writes one condition of a filter: a property, a test, its values.
class _ConditionDialog extends StatefulWidget {
  const _ConditionDialog({this.token});
  final _Token? token;

  @override
  State<_ConditionDialog> createState() => _ConditionDialogState();
}

class _ConditionDialogState extends State<_ConditionDialog> {
  String _key = 'text';
  _Op _op = _Op.contains;
  final _picked = <String>{};
  final _value = TextEditingController();

  @override
  void initState() {
    super.initState();
    final t = widget.token;
    if (t == null) return;
    final key = t.key == 'tag' ? 'tags' : t.key;
    final v = t.value, low = v.toLowerCase();
    if (key == null || key == 'title') {
      _key = key ?? 'text';
      _op = t.not ? _Op.lacks : _Op.contains;
      _value.text = v;
      return;
    }
    _key = key;
    if (low == 'any' || (low == 'none' && t.not)) {
      _op = _Op.isSet;
    } else if (low == 'none') {
      _op = _Op.isEmpty;
    } else if (RegExp(r'^(>=|<=|>|<)(.*)$').firstMatch(v) case final m?) {
      _op = switch (m[1]) { '>' => _Op.greater, '>=' => _Op.atLeast, '<' => _Op.less, _ => _Op.atMost };
      _value.text = m[2]!;
    } else if (_choices(WorkspaceScope.read(context).project) != null) {
      _op = t.not ? _Op.noneOf : _Op.anyOf;
      _picked.addAll(v.split(',').where((x) => x.isNotEmpty));
    } else {
      _op = t.not ? _Op.notEquals : _Op.equals;
      _value.text = v;
    }
  }

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  /// The values [_key] can take, to tick, when it is a list of them.
  List<({String value, String label})>? _choices(Project project) {
    final schema = project.schema;
    return switch (_key) {
      'status' => [
        for (final s in {for (final t in schema.types.values) for (final s in t.statuses) s.value: s}.values)
          (value: s.value, label: s.name),
      ],
      'type' => [for (final t in schema.types.values) (value: t.key, label: t.name)],
      'tags' => [
        for (final t in ({for (final a in project.artifacts) ...a.tags}.toList()..sort())) (value: t, label: '#$t'),
      ],
      final k => switch (schema.fields[k]) {
        final f? when f.isChoice => [for (final o in f.options) (value: o.value, label: o.name)],
        final f? when f.kind == FieldKind.checkbox => const [(value: 'true', label: 'Checked'), (value: 'false', label: 'Not checked')],
        _ => null,
      },
    };
  }

  List<_Op> _ops(Project project) {
    if (_key == 'text' || _key == 'title') return const [_Op.contains, _Op.lacks];
    if (_key == 'folder') return const [_Op.equals];
    if (_choices(project) != null) return const [_Op.anyOf, _Op.noneOf, _Op.isSet, _Op.isEmpty];
    final kind = project.schema.fields[_key]?.kind;
    final ordered = kind == FieldKind.number || kind == FieldKind.date || _key == 'created' || _key == 'updated';
    return [
      if (_key != 'created' && _key != 'updated') ...[_Op.equals, _Op.notEquals],
      if (ordered) ...[_Op.greater, _Op.atLeast, _Op.less, _Op.atMost],
      if (_key != 'created' && _key != 'updated') ...[_Op.isSet, _Op.isEmpty],
    ];
  }

  static String _opLabel(_Op op) => switch (op) {
    _Op.anyOf => 'is any of',
    _Op.noneOf => 'is none of',
    _Op.isSet => 'is set',
    _Op.isEmpty => 'is empty',
    _Op.equals => 'is',
    _Op.notEquals => 'is not',
    _Op.greater => 'is more than',
    _Op.atLeast => 'is at least',
    _Op.less => 'is less than',
    _Op.atMost => 'is at most',
    _Op.contains => 'has the words',
    _Op.lacks => 'lacks the words',
  };

  /// The condition in the search syntax, or null when it says nothing yet.
  String? _write() {
    final v = _value.text.trim();
    String quoted(String s) => s.contains(' ') ? '"$s"' : s;
    final key = _key == 'tags' ? 'tag' : _key;
    switch (_op) {
      case _Op.contains || _Op.lacks:
        if (v.isEmpty) return null;
        final sign = _op == _Op.lacks ? '-' : '';
        final words = v.split(RegExp(r'\s+'));
        return _key == 'title' ? words.map((w) => '${sign}title:$w').join(' ') : words.map((w) => '$sign$w').join(' ');
      case _Op.anyOf || _Op.noneOf:
        if (_picked.isEmpty) return null;
        return '${_op == _Op.noneOf ? '-' : ''}$key:${_picked.join(',')}';
      case _Op.isSet:
        return '$key:any';
      case _Op.isEmpty:
        return '$key:none';
      case _Op.equals || _Op.notEquals:
        if (v.isEmpty) return null;
        if (_key == 'folder') return 'in:${quoted(v)}';
        return '${_op == _Op.notEquals ? '-' : ''}$key:${quoted(v)}';
      case _Op.greater || _Op.atLeast || _Op.less || _Op.atMost:
        if (v.isEmpty) return null;
        final op = switch (_op) { _Op.greater => '>', _Op.atLeast => '>=', _Op.less => '<', _ => '<=' };
        return '$key:$op${v.replaceAll(' ', '')}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final project = WorkspaceScope.of(context).project;
    final keys = ['text', 'title', ...project.viewProperties, 'created', 'updated'];
    final ops = _ops(project);
    if (!ops.contains(_op)) _op = ops.first;
    final choices = _op == _Op.anyOf || _op == _Op.noneOf ? _choices(project) : null;
    final needsValue = !{_Op.isSet, _Op.isEmpty, _Op.anyOf, _Op.noneOf}.contains(_op);
    final kind = project.schema.fields[_key]?.kind;
    return AlertDialog(
      title: Text(widget.token == null ? 'Add a condition' : 'Change the condition'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: _key,
                    items: [
                      for (final k in keys)
                        DropdownMenuItem(value: k, child: Text(k == 'text' ? 'Text (title or body)' : project.propertyName(k))),
                    ],
                    onChanged: (k) => setState(() {
                      _key = k!;
                      _picked.clear();
                    }),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButton<_Op>(
                    isExpanded: true,
                    value: _op,
                    items: [for (final o in ops) DropdownMenuItem(value: o, child: Text(_opLabel(o)))],
                    onChanged: (o) => setState(() => _op = o!),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (choices != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final c in choices)
                      CheckboxListTile(
                        dense: true,
                        value: _picked.contains(c.value),
                        title: Text(c.label),
                        onChanged: (on) => setState(() => on! ? _picked.add(c.value) : _picked.remove(c.value)),
                      ),
                  ],
                ),
              ),
            if (needsValue)
              TextField(
                controller: _value,
                autofocus: true,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: switch (_key) {
                    'folder' => 'A folder\'s title',
                    'created' || 'updated' => 'A day: 2026-06-01',
                    _ when kind == FieldKind.date => 'A day: 2026-06-01',
                    _ when kind == FieldKind.number => 'A number',
                    _ => 'Words',
                  },
                ),
                onSubmitted: (_) {
                  if (_write() case final w?) Navigator.pop(context, w);
                },
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (_write() case final w?) Navigator.pop(context, w);
          },
          child: Text(widget.token == null ? 'Add' : 'Change'),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------ properties

/// What a card or a row shows of property [key] of [a]: a status badge, a
/// type, tags, a folder, a date, a field's badge; null when it has none.
Widget? _propertyValue(BuildContext context, Project project, Artifact a, String key, {bool big = false}) {
  final scheme = Theme.of(context).colorScheme;
  final small = TextStyle(fontSize: big ? 13 : 11.5, color: scheme.onSurfaceVariant);
  switch (key) {
    case 'status':
      final s = project.schema.type(a.type)?.status(a.status);
      return s == null ? null : StatusBadge(status: s);
    case 'type':
      final t = project.schema.type(a.type);
      return t == null ? null : Text(t.name, style: small);
    case 'tags':
      if (a.tags.isEmpty) return null;
      return Wrap(
        spacing: 6,
        children: [for (final t in a.tags) Text('#$t', style: small.copyWith(color: tagColor(project, t)))],
      );
    case 'folder':
      final f = a.parent == null ? null : project.artifact(a.parent!);
      return f == null ? null : Text(f.title, style: small, overflow: TextOverflow.ellipsis);
    case 'created' || 'updated':
      final d = DateTime.tryParse(key == 'created' ? a.created : a.updated)?.toLocal();
      if (d == null) return null;
      String two(int n) => n.toString().padLeft(2, '0');
      return Text('${d.year}-${two(d.month)}-${two(d.day)}', style: small);
    default:
      final f = project.schema.fields[key];
      final v = a.fields[key];
      if (f == null || v == null || v == false || (v is List && v.isEmpty)) return null;
      return FieldBadge(field: f, value: v, big: big);
  }
}

// ----------------------------------------------------------------- board

/// A view laid out as a board: a column a group; with a sub-group, the
/// groups are cut into swimlanes, a row each.
class _ViewBoard extends StatelessWidget {
  const _ViewBoard({required this.kanbanId, required this.kanban, required this.resolved});
  final String kanbanId;
  final Kanban kanban;
  final ViewGroups resolved;

  KanbanView get view => resolved.view;

  Widget _header(BuildContext context, ViewGroup g) {
    final scheme = Theme.of(context).colorScheme;
    final ws = WorkspaceScope.read(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 2),
      child: Row(
        children: [
          if (hexColor(g.color) case final c?)
            Padding(
              padding: const EdgeInsets.only(right: 7),
              child: Container(width: 9, height: 9, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
            ),
          Expanded(child: ClippedText(g.title, maxLines: 2, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
          _countPill(scheme, {...g.cards}.length),
          IconButton(
            tooltip: 'Hide this group',
            iconSize: 16,
            visualDensity: VisualDensity.compact,
            onPressed: () {
              final v = _editable(view)..hidden.add(g.key);
              _saveView(context, kanbanId, v, label: 'Hide group');
            },
            icon: Icon(Icons.visibility_off_outlined, color: scheme.onSurfaceVariant),
          ),
          if (ws.project.readKanban(kanbanId).columns.isEmpty) const SizedBox.shrink(),
        ],
      ),
    );
  }

  /// The cards of group [g] in lane [lane], each a place to drop before.
  Widget _cell(BuildContext context, ViewGroup g, String lane, List<String> ids, {required bool scrolls}) {
    final ws = WorkspaceScope.read(context);
    final cards = [for (final id in ids) ?ws.project.artifact(id)];
    Widget slot(String? before, Widget child) => DragTarget<Object>(
      onWillAcceptWithDetails: (d) => !(d.data is _CardDrag && (d.data as _CardDrag).id == before),
      onAcceptWithDetails: (d) => _dropInView(context, kanbanId, kanban, view, d.data, group: g.key, lane: lane, before: before),
      builder: (context, candidates, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (candidates.isNotEmpty)
            Container(
              height: 3,
              margin: const EdgeInsets.only(bottom: 4),
              decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary, borderRadius: BorderRadius.circular(2)),
            ),
          child,
        ],
      ),
    );
    final children = [
      for (final (i, a) in cards.indexed)
        slot(
          a.id,
          _Card(
            kanbanId: kanbanId,
            artifact: a,
            properties: view.properties.isEmpty ? null : view.properties,
            dragData: _CardDrag(a.id, g.key, lane),
            key: ValueKey('${g.key}/$lane/${a.id}/$i'),
          ),
        ),
      slot(null, const SizedBox(height: 36)),
    ];
    return scrolls
        ? ListView(padding: const EdgeInsets.fromLTRB(8, 4, 8, 8), children: children)
        : Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final groups = resolved.groups;
    BoxDecoration box() => BoxDecoration(color: scheme.surfaceContainer, borderRadius: BorderRadius.circular(10));
    if (view.subgroup == null) {
      return _ColumnsScroll(
        children: [
          for (final g in groups)
            Container(
              width: _columnWidth,
              margin: const EdgeInsets.only(right: 12),
              decoration: box(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(context, g),
                  Expanded(child: _cell(context, g, '', g.lanes.first.cards, scrolls: true)),
                ],
              ),
            ),
        ],
      );
    }
    // Swimlanes: a header row of groups, then a row of cells a lane.
    final width = groups.length * (_columnWidth + 12) + 28;
    return _ColumnsScroll(
      children: [
        SizedBox(
          width: width,
          child: ListView(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final g in groups)
                    Container(width: _columnWidth, margin: const EdgeInsets.only(right: 12), decoration: box(), child: _header(context, g)),
                ],
              ),
              for (final (i, lane) in resolved.lanes.indexed)
                _Lane(
                  title: lane.title,
                  color: lane.color,
                  count: {for (final g in groups) ...g.lanes[i].cards}.length,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final g in groups)
                        Container(
                          width: _columnWidth,
                          margin: const EdgeInsets.only(right: 12),
                          decoration: box(),
                          child: _cell(context, g, lane.key, g.lanes[i].cards, scrolls: false),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A swimlane: its title, its count, and its row, which can be folded.
class _Lane extends StatefulWidget {
  const _Lane({required this.title, required this.color, required this.count, required this.child});
  final String title;
  final String? color;
  final int count;
  final Widget child;

  @override
  State<_Lane> createState() => _LaneState();
}

class _LaneState extends State<_Lane> {
  bool _folded = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _folded = !_folded),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_folded ? Icons.chevron_right_rounded : Icons.expand_more_rounded, size: 18),
                if (hexColor(widget.color) case final c?)
                  Padding(
                    padding: const EdgeInsets.only(left: 4, right: 6),
                    child: Container(width: 9, height: 9, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
                  ),
                Text(widget.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                const SizedBox(width: 8),
                _countPill(scheme, widget.count),
              ],
            ),
          ),
        ),
        if (!_folded) widget.child,
      ],
    );
  }
}

// ----------------------------------------------------------- table, list

/// A view laid out as a table (a row a document, a column a property,
/// values edited in place; a header sorts) or a list (compact rows).
/// Groups are headings, folded with a click; rows drag between them.
class _ViewRows extends StatelessWidget {
  const _ViewRows({required this.kanbanId, required this.kanban, required this.resolved});
  final String kanbanId;
  final Kanban kanban;
  final ViewGroups resolved;

  KanbanView get view => resolved.view;
  bool get table => view.layout == KanbanLayout.table;

  /// The columns of the table: the view's properties, else the status (if
  /// anything has one) and the fields shown on cards.
  List<String> _columns(Project project) {
    if (view.properties.isNotEmpty) return view.properties;
    return [
      'status',
      for (final f in project.schema.fields.values)
        if (f.onCards) f.key,
      'updated',
    ];
  }

  static double _width(String key) => switch (key) {
    'status' || 'type' => 130,
    'tags' => 170,
    'folder' => 160,
    'created' || 'updated' => 100,
    _ => 150,
  };

  void _sortBy(BuildContext context, String key) {
    final v = _editable(view);
    final now = v.sort.firstOrNull;
    v.sort
      ..clear()
      ..addAll([
        if (now?.key != key) KanbanSort(key) else if (!now!.descending) KanbanSort(key, descending: true),
      ]);
    _saveView(context, kanbanId, v, label: 'Sort view');
  }

  Widget _cell(BuildContext context, Workspace ws, Artifact a, String key) {
    final project = ws.project;
    final field = project.schema.fields[key];
    if (field != null && field.appliesTo(a.type)) return FieldEditor(artifact: a, field: field);
    final s = key == 'status' ? project.schema.type(a.type)?.status(a.status) : null;
    if (s != null) {
      return InkWell(
        onTap: () async {
          final box = context.findRenderObject() as RenderBox?;
          final at = box == null ? Offset.zero : box.localToGlobal(Offset.zero);
          final moves = statusMoves(project.schema, a);
          final choice = await menuAt(context, at, [
            for (final m in moves) PopupMenuItem(value: m.value, height: 32, child: Text(m.label)),
          ]);
          if (choice != null) applyStatusMove(ws, a.id, choice);
        },
        child: StatusBadge(status: s),
      );
    }
    return _propertyValue(context, project, a, key) ?? const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final columns = table ? _columns(ws.project) : view.properties;
    final titleWidth = table ? 360.0 : 0.0;
    final total = titleWidth + columns.fold(0.0, (w, k) => w + _width(k)) + 40;
    final sorted = {for (final s in view.sort) s.key: s.descending};

    Widget headerCell(String key, double width) => SizedBox(
      width: width,
      child: InkWell(
        onTap: () => _sortBy(context, key),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  ws.project.propertyName(key),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                ),
              ),
              if (sorted[key] case final down?)
                Icon(down ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded, size: 13, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );

    Widget row(Artifact a, ViewGroup g, String lane) {
      final content = Container(
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)))),
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            SizedBox(
              width: table ? titleWidth : null,
              child: InkWell(
                onTap: () => a.kind == ArtifactKind.document ? showArtifactWindow(context, a.id) : ws.open(a.id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  child: Row(
                    mainAxisSize: table ? MainAxisSize.max : MainAxisSize.min,
                    children: [
                      artifactIcon(context, a, size: 15),
                      const SizedBox(width: 8),
                      if (table)
                        Expanded(child: ClippedText(a.title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)))
                      else
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 520),
                          child: ClippedText(a.title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (table)
              for (final k in columns)
                SizedBox(
                  width: _width(k),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Align(alignment: Alignment.centerLeft, child: _cell(context, ws, a, k)),
                  ),
                )
            else ...[
              const SizedBox(width: 12),
              for (final k in columns)
                if (_propertyValue(context, ws.project, a, k) case final w?)
                  Padding(padding: const EdgeInsets.only(right: 10), child: w),
            ],
          ],
        ),
      );
      return DragTarget<Object>(
        onAcceptWithDetails: (d) => _dropInView(context, kanbanId, kanban, view, d.data, group: g.key, lane: lane, before: a.id),
        builder: (context, candidates, _) => Container(
          decoration: candidates.isEmpty
              ? null
              : BoxDecoration(border: Border(top: BorderSide(color: scheme.primary, width: 2))),
          child: Draggable<Object>(
            data: _CardDrag(a.id, g.key, lane),
            feedback: Material(
              elevation: 6,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Text(a.title, style: const TextStyle(fontSize: 13.5)),
              ),
            ),
            childWhenDragging: Opacity(opacity: 0.4, child: content),
            child: content,
          ),
        ),
      );
    }

    final hasGroups = view.group != null || kanban.columns.length > 1 || view.subgroup != null;
    final body = ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        if (table)
          Container(
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: scheme.outlineVariant))),
            child: Row(children: [headerCell('title', titleWidth), for (final k in columns) headerCell(k, _width(k))]),
          ),
        for (final g in resolved.groups)
          _RowGroup(
            title: hasGroups ? g.title : null,
            color: g.color,
            count: {...g.cards}.length,
            onDrop: (data) => _dropInView(context, kanbanId, kanban, view, data, group: g.key, lane: g.lanes.first.key),
            children: [
              for (final (i, lane) in resolved.lanes.indexed)
                if (view.subgroup == null)
                  for (final id in g.lanes[i].cards) ?(ws.project.artifact(id) == null ? null : row(ws.project.artifact(id)!, g, lane.key))
                else if (g.lanes[i].cards.isNotEmpty || !view.hideEmpty)
                  _RowGroup(
                    title: lane.title,
                    color: lane.color,
                    count: g.lanes[i].cards.length,
                    nested: true,
                    onDrop: (data) => _dropInView(context, kanbanId, kanban, view, data, group: g.key, lane: lane.key),
                    children: [
                      for (final id in g.lanes[i].cards) ?(ws.project.artifact(id) == null ? null : row(ws.project.artifact(id)!, g, lane.key)),
                    ],
                  ),
            ],
          ),
      ],
    );
    if (!table) return body;
    // A wide table scrolls sideways.
    return LayoutBuilder(
      builder: (context, constraints) => _ColumnsScroll(
        padding: 0,
        children: [SizedBox(width: math.max(total, constraints.maxWidth), child: body)],
      ),
    );
  }
}

/// A group of rows under its heading (none for a view of one group),
/// folded with a click; a card dropped on the heading joins the group.
class _RowGroup extends StatefulWidget {
  const _RowGroup({
    required this.title,
    required this.color,
    required this.count,
    required this.children,
    required this.onDrop,
    this.nested = false,
  });
  final String? title;
  final String? color;
  final int count;
  final List<Widget> children;
  final void Function(Object data) onDrop;
  final bool nested;

  @override
  State<_RowGroup> createState() => _RowGroupState();
}

class _RowGroupState extends State<_RowGroup> {
  bool _folded = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (widget.title == null) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.children);
    return Padding(
      padding: EdgeInsets.only(left: widget.nested ? 18 : 0, top: widget.nested ? 4 : 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DragTarget<Object>(
            onAcceptWithDetails: (d) => widget.onDrop(d.data),
            builder: (context, candidates, _) => InkWell(
              onTap: () => setState(() => _folded = !_folded),
              child: Container(
                color: candidates.isEmpty ? null : scheme.primary.withValues(alpha: 0.08),
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Icon(_folded ? Icons.chevron_right_rounded : Icons.expand_more_rounded, size: 18),
                    if (hexColor(widget.color) case final c?)
                      Padding(
                        padding: const EdgeInsets.only(left: 4, right: 6),
                        child: Container(width: 9, height: 9, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
                      ),
                    Text(
                      widget.title!,
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: widget.nested ? 13 : 14),
                    ),
                    const SizedBox(width: 8),
                    _countPill(scheme, widget.count),
                  ],
                ),
              ),
            ),
          ),
          if (!_folded) ...widget.children,
        ],
      ),
    );
  }
}
