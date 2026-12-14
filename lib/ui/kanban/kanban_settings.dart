part of 'kanban_screen.dart';

/// The view of [kanban] shown: the one picked last, else its first, else
/// its own columns.
KanbanView _shownView(Workspace ws, String kanbanId, Kanban kanban) =>
    kanban.view(ws.kanbanViews[kanbanId] ?? '') ?? kanban.views.firstOrNull ?? KanbanViews.columnsView();

void _setScope(
  BuildContext context,
  String kanbanId,
  KanbanScope scope,
) => WorkspaceScope.read(context).mutate(
  label: 'Kanban scope',
  (p) => p.setKanbanScope(kanbanId, folder: scope.folder, tags: scope.tags, types: scope.types),
);

/// [list] with [value] added, or taken out when it is there.
List<String> _toggled(List<String> list, String value) =>
    list.contains(value) ? [for (final v in list) if (v != value) v] : [...list, value];

/// One tied column per value of [by] (`status:<type>`, `field:<key>` or
/// `type`), in order, then the plain columns as they were. Columns
/// already tied to one of the values keep their order of cards.
void _fillColumns(BuildContext context, String kanbanId, Kanban kanban, String by) {
  final ws = WorkspaceScope.read(context);
  final schema = ws.project.schema;
  final scope = kanban.scope;
  final statusOf = by.startsWith('status:') ? schema.type(by.substring(7)) : null;
  final field = by.startsWith('field:') ? schema.fields[by.substring(6)] : null;
  final wanted = <(String, String)>[
    if (statusOf != null)
      for (final s in statusOf.statuses) ('status:${s.value}', s.name)
    else if (field != null)
      for (final o in field.options) ('${field.key}:${o.value}', o.name)
    else
      for (final t in schema.types.values) ('type:${t.key}', t.name),
  ];
  final existing = {for (final c in kanban.columns) ?c.tie: c};
  final specs = <KanbanColumnSpec>[
    for (final (tie, title) in wanted) (id: existing[tie]?.id, title: existing[tie]?.title ?? title, tag: tie),
    for (final c in kanban.columns)
      if (!c.isTied) (id: c.id, title: c.title, tag: null),
  ];
  ws.mutate(label: 'Columns from ${statusOf != null ? 'status' : field?.name ?? 'type'}', (p) {
    p.setKanbanScope(
      kanbanId,
      folder: scope.folder,
      tags: scope.tags,
      // Statuses belong to a type; grouping by type shows every type.
      types: statusOf != null ? [statusOf.key] : (field == null ? const [] : scope.types),
    );
    p.setKanbanColumns(kanbanId, specs);
  });
}

void _duplicateView(BuildContext context, String kanbanId, KanbanView view) {
  final copy = KanbanView.fromJson(
    _editable(view).toJson()
      ..['id'] = 'v${newId(5)}'
      ..['name'] = '${view.name} copy',
  );
  if (view.id.isEmpty) _saveView(context, kanbanId, _editable(view));
  _saveView(context, kanbanId, copy, label: 'Duplicate view');
}

void _deleteView(BuildContext context, String kanbanId, KanbanView view) {
  final ws = WorkspaceScope.read(context);
  ws.kanbanViews.remove(kanbanId);
  ws.mutate(label: 'Delete view', (p) => p.deleteKanbanView(kanbanId, view.id));
}

enum _Page { main, group, lanes, sort, properties, source, folder, type, tag, columns }

/// A Kanban's view settings in the side panel: the view's name and
/// layout, its filter, how it groups and sorts, what cards show, where
/// its documents come from; then what the Kanban takes in, for every view.
/// Each setting with choices opens a page of its own.
class KanbanViewPanel extends StatefulWidget {
  const KanbanViewPanel({super.key, required this.kanbanId});
  final String kanbanId;

  @override
  State<KanbanViewPanel> createState() => _KanbanViewPanelState();
}

class _KanbanViewPanelState extends State<KanbanViewPanel> {
  _Page _page = _Page.main;
  String _find = '';
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  String? _nameOf;

  String get kanbanId => widget.kanbanId;

  @override
  void dispose() {
    _name.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _go(_Page page) => setState(() {
    _page = page;
    _find = '';
  });

  bool _found(String text) => text.toLowerCase().contains(_find.trim().toLowerCase());

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final Kanban kanban;
    try {
      kanban = ws.project.readKanban(kanbanId);
    } on ProjectException catch (e) {
      return Center(child: Text(e.message));
    }
    final view = _shownView(ws, kanbanId, kanban);
    if (_nameOf != view.id || (!_nameFocus.hasFocus && _name.text != view.name)) {
      _nameOf = view.id;
      _name.text = view.name;
    }
    void change(void Function(KanbanView v) edit, {String label = 'Change view'}) {
      final v = _editable(view);
      edit(v);
      _saveView(context, kanbanId, v, label: label);
    }

    final board = view.layout == KanbanLayout.board;
    final (title, children) = switch (_page) {
      _Page.main => ('', _main(context, ws, kanban, view, change)),
      _Page.group => ('Group by', _group(context, ws, kanban, view, change)),
      _Page.lanes => (board ? 'Swimlanes' : 'Sub-groups', _lanes(context, ws, view, change)),
      _Page.sort => ('Sort', _sort(context, ws, view, change)),
      _Page.properties => ('Property visibility', _properties(context, ws, view, change)),
      _Page.source => ('Documents shown', _source(context, view, change)),
      _Page.folder => ('Folder', _folder(context, ws, kanban)),
      _Page.type => ('Type', _type(context, ws, kanban)),
      _Page.tag => ('Tag', _tag(context, ws, kanban)),
      _Page.columns => ('Columns from…', _columns(context, ws, kanban)),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_page != _Page.main) PanelHeader(title: title, onBack: () => _go(_Page.main)),
        Expanded(
          child: ListView(padding: const EdgeInsets.only(top: 4, bottom: 16), children: children),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- main

  List<Widget> _main(
    BuildContext context,
    Workspace ws,
    Kanban kanban,
    KanbanView view,
    void Function(void Function(KanbanView v), {String label}) change,
  ) {
    final project = ws.project;
    final schema = project.schema;
    final board = view.layout == KanbanLayout.board;
    final scope = kanban.scope;
    final folder = scope.folder == null ? null : project.artifact(scope.folder!);
    final type = schema.type(scope.type);
    String name(String? key, String none) => key == null ? none : project.propertyName(key);
    void rename() {
      final text = _name.text.trim();
      if (text.isNotEmpty && text != view.name) change((v) => v.name = text, label: 'Rename view');
    }

    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: TextField(
          controller: _name,
          focusNode: _nameFocus,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
          onSubmitted: (_) => rename(),
          onTapOutside: (_) {
            if (_nameFocus.hasFocus) {
              rename();
              _nameFocus.unfocus();
            }
          },
          decoration: InputDecoration(
            isDense: true,
            labelText: 'View name',
            prefixIcon: Icon(_ViewTabs.layoutIcon(view.layout), size: 17),
            prefixIconConstraints: const BoxConstraints(minWidth: 36),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
          ),
        ),
      ),
      const PanelSection('Layout'),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
        child: Row(
          children: [
            for (final (i, l) in KanbanLayout.values.indexed) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: _LayoutTile(
                  layout: l,
                  selected: view.layout == l,
                  onTap: () => change((v) => v.layout = l, label: 'View layout'),
                ),
              ),
            ],
          ],
        ),
      ),
      const PanelSection('Filter'),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 0),
        child: FilterBar(
          filter: view.filter,
          onChange: (f) => change((v) => v.filter = f, label: 'Filter view'),
        ),
      ),
      if (view.filter.trim().isEmpty)
        const PanelNote('Every document shows. Add a filter to show only the ones that match.'),
      const PanelSection('Arrange'),
      PanelRow(
        icon: Icons.view_column_outlined,
        label: 'Group by',
        value: name(view.group, 'Kanban columns'),
        tooltip: 'What the columns are: the Kanban\'s own, or one for each value of a property',
        more: true,
        onTap: () => _go(_Page.group),
      ),
      PanelRow(
        icon: Icons.table_rows_outlined,
        label: board ? 'Swimlanes' : 'Sub-groups',
        value: name(view.subgroup, 'None'),
        tooltip: board
            ? 'Cuts every column into rows, one for each value of a property'
            : 'Splits each group by a second property',
        more: true,
        onTap: () => _go(_Page.lanes),
      ),
      PanelRow(
        icon: Icons.sort_rounded,
        label: 'Sort',
        value: view.sort.isEmpty
            ? 'By hand'
            : view.sort.map((s) => '${project.propertyName(s.key)} ${s.descending ? '↓' : '↑'}').join(', '),
        tooltip: 'The order of the cards in each group',
        more: true,
        onTap: () => _go(_Page.sort),
      ),
      PanelRow(
        icon: Icons.visibility_outlined,
        label: switch (view.layout) {
          KanbanLayout.board => 'Shown on cards',
          KanbanLayout.table => 'Table columns',
          KanbanLayout.list => 'Shown in rows',
        },
        value: view.properties.isNotEmpty
            ? '${view.properties.length} shown'
            : switch (view.layout) {
                KanbanLayout.board => 'Usual badges',
                KanbanLayout.table => 'Usual columns',
                KanbanLayout.list => 'Title only',
              },
        tooltip: 'Which properties show next to each title',
        more: true,
        onTap: () => _go(_Page.properties),
      ),
      PanelRow(
        icon: Icons.inventory_2_outlined,
        label: 'Documents shown',
        value: view.source == KanbanSource.board ? 'On this Kanban' : 'All in scope',
        tooltip: 'Only the cards placed on this Kanban, or every document its scope takes in',
        more: true,
        onTap: () => _go(_Page.source),
      ),
      PanelSwitch(
        icon: Icons.layers_clear_outlined,
        label: 'Hide empty groups',
        value: view.hideEmpty,
        onChanged: (on) => change((v) => v.hideEmpty = on),
      ),
      if (view.hidden.isNotEmpty)
        PanelRow(
          icon: Icons.visibility_off_outlined,
          label: '${view.hidden.length} hidden group(s)',
          value: 'Show',
          tooltip: 'Groups hidden from their header: pick which come back',
          more: true,
          onTap: () => _go(_Page.group),
        ),
      const PanelDivider(),
      const PanelSection('Kanban · every view'),
      const PanelNote(
        'Tied columns, and views that show every document in scope, take in the documents that match these.',
      ),
      PanelRow(
        icon: folder == null ? Icons.public_rounded : Icons.folder_outlined,
        label: 'Folder',
        value: folder?.title ?? 'Anywhere',
        more: true,
        onTap: () => _go(_Page.folder),
      ),
      PanelRow(
        icon: type == null ? Icons.category_outlined : iconNamed(type.icon) ?? Icons.label_outline_rounded,
        iconColor: hexColor(type?.color),
        label: scope.types.length > 1 ? 'Types' : 'Type',
        value: scope.types.isEmpty ? 'Any type' : scope.types.map((k) => schema.type(k)?.name ?? k).join(', '),
        more: true,
        onTap: () => _go(_Page.type),
      ),
      PanelRow(
        icon: Icons.sell_outlined,
        iconColor: scope.tags.length == 1 ? tagColor(project, scope.tags.single) : null,
        label: scope.tags.length > 1 ? 'Tags' : 'Tag',
        value: scope.tags.isEmpty ? 'Any tag' : scope.tags.join(', '),
        more: true,
        onTap: () => _go(_Page.tag),
      ),
      PanelRow(
        icon: Icons.view_week_outlined,
        label: 'Columns from…',
        description: 'A column for each status, field value or type',
        more: true,
        onTap: () => _go(_Page.columns),
      ),
      const PanelDivider(),
      PanelRow(icon: Icons.copy_rounded, label: 'Duplicate view', onTap: () => _duplicateView(context, kanbanId, view)),
      if (kanban.views.length > 1)
        PanelRow(
          icon: Icons.delete_outline_rounded,
          label: 'Delete view',
          danger: true,
          onTap: () => _deleteView(context, kanbanId, view),
        ),
    ];
  }

  // -------------------------------------------------------- group, lanes

  List<Widget> _group(
    BuildContext context,
    Workspace ws,
    Kanban kanban,
    KanbanView view,
    void Function(void Function(KanbanView v), {String label}) change,
  ) {
    final project = ws.project;
    final scheme = Theme.of(context).colorScheme;
    final keys = project.viewProperties.where((k) => _found(project.propertyName(k)));
    // Every group, hidden ones included, to show or hide.
    final all = ws.project.resolveViewOf(
      kanbanId,
      kanban,
      _editable(view)
        ..hidden.clear()
        ..hideEmpty = false,
    );
    final hidden = view.hidden.toSet();
    return [
      const PanelNote(
        'The columns: the ones set up on the Kanban, or one for each value of a property. '
        'Dropping a card in a property\'s column sets that value.',
      ),
      PanelSearch(hint: 'Find a property…', onChanged: (v) => setState(() => _find = v)),
      if (_found('Kanban columns'))
        PanelRow(
          icon: Icons.view_column_outlined,
          label: 'Kanban columns',
          description: 'The columns as set up, cards in the order you put them',
          selected: view.group == null,
          onTap: () => change((v) {
            v.group = null;
            v.hidden.clear();
          }, label: 'Group view'),
        ),
      for (final k in keys)
        PanelRow(
          icon: filterPropertyIcon(project, k),
          label: project.propertyName(k),
          selected: view.group == k,
          onTap: () => change((v) {
            v.group = k;
            v.hidden.clear();
            if (v.subgroup == k) v.subgroup = null;
          }, label: 'Group view'),
        ),
      if (all.groups.isNotEmpty) ...[
        const PanelDivider(),
        PanelSection(
          'Groups',
          action: hidden.length == all.groups.length ? 'Show all' : 'Hide all',
          onAction: () => change((v) {
            final hide = hidden.length != all.groups.length;
            v.hidden.clear();
            if (hide) v.hidden.addAll(all.groups.map((g) => g.key));
          }, label: 'Show or hide groups'),
        ),
        for (final g in all.groups)
          PanelRow(
            leading: SizedBox(
              width: 20,
              child: Center(
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: hexColor(g.color),
                    shape: BoxShape.circle,
                    border: Border.all(color: hexColor(g.color) ?? scheme.outline),
                  ),
                ),
              ),
            ),
            label: g.title.isEmpty ? 'None' : _plainTitle(view.group, g.key, g.title),
            value: '${{...g.cards}.length}',
            dimmed: hidden.contains(g.key),
            trailing: PanelEye(
              shown: !hidden.contains(g.key),
              onTap: () => change(
                (v) => v.hidden.contains(g.key) ? v.hidden.remove(g.key) : v.hidden.add(g.key),
                label: hidden.contains(g.key) ? 'Show group' : 'Hide group',
              ),
            ),
          ),
        PanelSwitch(
          icon: Icons.layers_clear_outlined,
          label: 'Hide empty groups',
          value: view.hideEmpty,
          onChanged: (on) => change((v) => v.hideEmpty = on),
        ),
      ],
    ];
  }

  List<Widget> _lanes(
    BuildContext context,
    Workspace ws,
    KanbanView view,
    void Function(void Function(KanbanView v), {String label}) change,
  ) {
    final project = ws.project;
    final board = view.layout == KanbanLayout.board;
    return [
      PanelNote(
        board
            ? 'Cuts every column into rows, one for each value of a second property: priorities across statuses, say.'
            : 'Splits each group into smaller ones, by a second property.',
      ),
      PanelSearch(hint: 'Find a property…', onChanged: (v) => setState(() => _find = v)),
      if (_found('None'))
        PanelRow(
          icon: Icons.block_rounded,
          label: 'None',
          selected: view.subgroup == null,
          onTap: () => change((v) => v.subgroup = null, label: 'Sub-group view'),
        ),
      for (final k in project.viewProperties)
        if (k != view.group && _found(project.propertyName(k)))
          PanelRow(
            icon: filterPropertyIcon(project, k),
            label: project.propertyName(k),
            selected: view.subgroup == k,
            onTap: () => change((v) => v.subgroup = k, label: 'Sub-group view'),
          ),
    ];
  }

  // ----------------------------------------------------------------- sort

  List<Widget> _sort(
    BuildContext context,
    Workspace ws,
    KanbanView view,
    void Function(void Function(KanbanView v), {String label}) change,
  ) {
    final project = ws.project;
    final scheme = Theme.of(context).colorScheme;
    final used = {for (final s in view.sort) s.key};
    final keys = [
      'title',
      ...project.viewProperties,
      'created',
      'updated',
    ].where((k) => !used.contains(k) && _found(project.propertyName(k)));
    void sort(List<KanbanSort> Function(List<KanbanSort> s) edit) => change((v) {
      final next = edit([...v.sort]);
      v.sort
        ..clear()
        ..addAll(next);
    }, label: 'Sort view');
    return [
      PanelNote(
        view.sort.isEmpty ? 'Cards keep the order you drag them into. Pick a property to sort by it instead.' : 'The first sort decides; the next ones break its ties. While sorted, the sort sets the order, not dragging.',
      ),
      for (final (i, s) in view.sort.indexed)
        PanelRow(
          icon: filterPropertyIcon(project, s.key),
          label: '${i == 0 ? '' : 'then '}${project.propertyName(s.key)}',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: scheme.onSurface,
                  textStyle: const TextStyle(fontSize: 12.5),
                ),
                onPressed: () => sort((l) => l..[i] = KanbanSort(s.key, descending: !s.descending)),
                icon: Icon(s.descending ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded, size: 15),
                label: Text(s.descending ? 'Descending' : 'Ascending'),
              ),
              IconButton(
                tooltip: 'Remove this sort',
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                color: scheme.onSurfaceVariant,
                onPressed: () => sort((l) => l..removeAt(i)),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
      PanelSection(view.sort.isEmpty ? 'Sort by' : 'Then by'),
      PanelSearch(hint: 'Find a property…', onChanged: (v) => setState(() => _find = v)),
      for (final k in keys)
        PanelRow(
          icon: filterPropertyIcon(project, k),
          label: project.propertyName(k),
          onTap: () => sort((l) => l..add(KanbanSort(k))),
        ),
      if (view.sort.isNotEmpty) ...[
        const PanelDivider(),
        PanelRow(
          icon: Icons.pan_tool_alt_outlined,
          label: 'Order by hand instead',
          description: 'Drop the sorts: cards keep the order you drag them into',
          onTap: () => sort((_) => []),
        ),
      ],
    ];
  }

  // ----------------------------------------------------------- properties

  List<Widget> _properties(
    BuildContext context,
    Workspace ws,
    KanbanView view,
    void Function(void Function(KanbanView v), {String label}) change,
  ) {
    final project = ws.project;
    final scheme = Theme.of(context).colorScheme;
    final all = [...project.viewProperties, 'created', 'updated'];
    final shown = view.properties.where(all.contains).toList();
    final hiddenKeys = all.where((k) => !shown.contains(k)).toList();
    final searching = _find.trim().isNotEmpty;
    Widget row(String k, {required bool on, Widget? handle}) => PanelRow(
      key: ValueKey(k),
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?handle,
          SizedBox(width: 20, child: Icon(filterPropertyIcon(project, k), size: 17, color: scheme.onSurfaceVariant)),
        ],
      ),
      label: project.propertyName(k),
      dimmed: !on,
      trailing: PanelEye(
        shown: on,
        onTap: () => change(
          (v) => on ? v.properties.remove(k) : v.properties.add(k),
          label: on ? 'Hide property' : 'Show property',
        ),
      ),
    );
    return [
      PanelNote(switch (view.layout) {
        KanbanLayout.board => 'What each card shows under its title. Drag to change their order.',
        KanbanLayout.table => 'The table\'s columns after the title. Drag to change their order.',
        KanbanLayout.list => 'What each row shows after its title. Drag to change their order.',
      }),
      PanelSearch(hint: 'Find a property…', onChanged: (v) => setState(() => _find = v)),
      PanelSection(
        'Shown',
        action: shown.isEmpty ? null : 'Hide all',
        onAction: () => change((v) => v.properties.clear(), label: 'Hide properties'),
      ),
      if (shown.isEmpty)
        PanelNote(switch (view.layout) {
          KanbanLayout.board =>
            'None picked: cards show their usual badges (folder, tags and the fields shown on cards). '
                'Pick properties to show those instead.',
          KanbanLayout.table =>
            'None picked: the status, the fields shown on cards and when each changed. '
                'Pick properties to show those instead.',
          KanbanLayout.list => 'None picked: rows show only their title.',
        }),
      if (searching)
        for (final k in shown.where((k) => _found(project.propertyName(k)))) row(k, on: true)
      else
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (from, to) => change((v) {
            final list = [...shown];
            list.insert(to, list.removeAt(from));
            v.properties
              ..clear()
              ..addAll(list);
          }, label: 'Order properties'),
          children: [
            for (final (i, k) in shown.indexed)
              row(
                k,
                on: true,
                handle: ReorderableDragStartListener(
                  index: i,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: Icon(Icons.drag_indicator_rounded, size: 16, color: scheme.onSurfaceVariant),
                  ),
                ),
              ),
          ],
        ),
      PanelSection(
        'Hidden',
        action: hiddenKeys.isEmpty ? null : 'Show all',
        onAction: () => change((v) => v.properties.addAll(hiddenKeys), label: 'Show properties'),
      ),
      for (final k in hiddenKeys)
        if (_found(project.propertyName(k))) row(k, on: false, handle: searching ? null : const SizedBox(width: 16)),
    ];
  }

  // --------------------------------------------------------------- source

  List<Widget> _source(
    BuildContext context,
    KanbanView view,
    void Function(void Function(KanbanView v), {String label}) change,
  ) => [
    const PanelNote('Which documents this view starts from, before its filter.'),
    PanelRow(
      icon: Icons.view_kanban_outlined,
      label: 'On this Kanban',
      description: 'The cards placed on it, in its columns.',
      selected: view.source == KanbanSource.board,
      onTap: () => change((v) => v.source = KanbanSource.board, label: 'View documents'),
    ),
    PanelRow(
      icon: Icons.travel_explore_rounded,
      label: 'All in scope',
      description: 'Every document the Kanban takes in (its folder, type and tag), placed on it or not.',
      selected: view.source == KanbanSource.scope,
      onTap: () => change((v) => v.source = KanbanSource.scope, label: 'View documents'),
    ),
  ];

  // ---------------------------------------------------------------- scope

  List<Widget> _folder(BuildContext context, Workspace ws, Kanban kanban) {
    final scope = kanban.scope;
    return [
      const PanelNote('Take in only the documents inside this folder, at any depth.'),
      PanelSearch(hint: 'Find a folder…', onChanged: (v) => setState(() => _find = v)),
      for (final place in placesIn(ws.project))
        if (_found(place.id == null ? 'Anywhere' : place.label))
          Padding(
            padding: EdgeInsets.only(left: _find.isEmpty ? place.depth * 14.0 : 0),
            child: PanelRow(
              icon: place.id == null ? Icons.public_rounded : place.icon,
              label: place.id == null ? 'Anywhere in the project' : place.label,
              selected: scope.folder == place.id,
              onTap: () => _setScope(context, kanbanId, place.id == null ? scope.copyWith(clearFolder: true) : scope.copyWith(folder: place.id)),
            ),
          ),
    ];
  }

  List<Widget> _type(BuildContext context, Workspace ws, Kanban kanban) {
    final scope = kanban.scope;
    return [
      const PanelNote('Take in only the documents of these types: pick one or several. In a status column, each card takes that status in its own type.'),
      PanelRow(
        icon: Icons.category_outlined,
        label: 'Any type',
        selected: scope.types.isEmpty,
        onTap: () => _setScope(context, kanbanId, scope.copyWith(types: const [])),
      ),
      for (final t in ws.project.schema.types.values)
        PanelRow(
          icon: iconNamed(t.icon) ?? Icons.label_outline_rounded,
          iconColor: hexColor(t.color),
          label: t.name,
          description: t.description,
          selected: scope.types.contains(t.key),
          onTap: () => _setScope(context, kanbanId, scope.copyWith(types: _toggled(scope.types, t.key))),
        ),
    ];
  }

  List<Widget> _tag(BuildContext context, Workspace ws, Kanban kanban) {
    final scope = kanban.scope;
    final project = ws.project;
    final counts = project.tagCounts();
    return [
      const PanelNote('Take in only the documents with one of these tags: pick one or several.'),
      PanelSearch(hint: 'Find a tag…', onChanged: (v) => setState(() => _find = v)),
      if (_found('Any tag'))
        PanelRow(
          icon: Icons.sell_outlined,
          label: 'Any tag',
          selected: scope.tags.isEmpty,
          onTap: () => _setScope(context, kanbanId, scope.copyWith(tags: const [])),
        ),
      for (final (group, tags) in project.tagSections(counts.keys.where(_found))) ...[
        if (project.tagGroups.isNotEmpty) PanelSection(group?.name ?? 'Other tags'),
        for (final t in tags)
          PanelRow(
            icon: Icons.sell_outlined,
            iconColor: tagColor(project, t),
            label: t,
            description: project.tagDescription(t),
            value: '${counts[t]}',
            selected: scope.tags.contains(t),
            onTap: () => _setScope(context, kanbanId, scope.copyWith(tags: _toggled(scope.tags, t))),
          ),
      ],
    ];
  }

  List<Widget> _columns(BuildContext context, Workspace ws, Kanban kanban) {
    final schema = ws.project.schema;
    void fill(String by) {
      _fillColumns(context, kanbanId, kanban, by);
      _go(_Page.main);
    }

    return [
      const PanelNote(
        'Makes a tied column for each value, in order, and keeps your plain columns after them. '
        'A document then sits in the column of its value, and dragging it to another column changes the value.',
      ),
      for (final t in schema.types.values.where((t) => t.statuses.isNotEmpty))
        PanelRow(
          icon: iconNamed(t.icon) ?? Icons.flag_outlined,
          iconColor: hexColor(t.color),
          label: '${t.name} status',
          description: t.statuses.map((s) => s.name).join(' · '),
          onTap: () => fill('status:${t.key}'),
        ),
      for (final f in schema.fields.values.where((f) => f.isChoice && f.options.isNotEmpty))
        PanelRow(
          icon: filterPropertyIcon(ws.project, f.key),
          label: f.name,
          description: f.options.map((o) => o.name).join(' · '),
          onTap: () => fill('field:${f.key}'),
        ),
      PanelRow(
        icon: Icons.category_outlined,
        label: 'Type',
        description: schema.types.values.map((t) => t.name).join(' · '),
        onTap: () => fill('type'),
      ),
    ];
  }
}

/// A layout to pick: its icon and name, outlined when picked.
class _LayoutTile extends StatelessWidget {
  const _LayoutTile({required this.layout, required this.selected, required this.onTap});
  final KanbanLayout layout;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    return Tooltip(
      message: switch (layout) {
        KanbanLayout.board => 'Columns of cards',
        KanbanLayout.table => 'A row per document, a column per property',
        KanbanLayout.list => 'Compact rows',
      },
      waitDuration: const Duration(milliseconds: 500),
      child: PanelInk(
        radius: 8,
        onTap: onTap,
        // Ink, not a Container: the highlight paints over its colour.
        child: Ink(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? scheme.primary.withValues(alpha: 0.12) : null,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: selected ? scheme.primary : scheme.outlineVariant, width: selected ? 1.5 : 1),
          ),
          child: Column(
            children: [
              Icon(_ViewTabs.layoutIcon(layout), size: 20, color: color),
              const SizedBox(height: 3),
              Text(
                switch (layout) {
                  KanbanLayout.board => 'Board',
                  KanbanLayout.table => 'Table',
                  KanbanLayout.list => 'List',
                },
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? scheme.primary : scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
