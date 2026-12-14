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
    final scheme = Theme.of(context).colorScheme;
    PopupMenuItem<String> item(String value, IconData icon, String label, {bool danger = false}) => PopupMenuItem(
      value: value,
      height: 34,
      child: Row(
        children: [
          Icon(icon, size: 17, color: danger ? scheme.error : scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Text(label, style: TextStyle(color: danger ? scheme.error : null)),
        ],
      ),
    );
    final choice = await menuAt(context, at, [
      item('settings', Icons.tune_rounded, 'View settings'),
      item('rename', Icons.edit_outlined, 'Rename'),
      item('duplicate', Icons.copy_rounded, 'Duplicate'),
      if (kanban.views.length > 1) ...[
        item('left', Icons.arrow_back_rounded, 'Move left'),
        item('right', Icons.arrow_forward_rounded, 'Move right'),
        const PopupMenuDivider(),
        item('delete', Icons.delete_outline_rounded, 'Delete view', danger: true),
      ],
    ]);
    if (!context.mounted) return;
    switch (choice) {
      case 'settings':
        onSelect(view.id);
        ws.showViewSettings();
      case 'rename':
        final name = await promptText(context, title: 'Rename view', initial: view.name, action: 'Rename');
        if (name == null || name.trim().isEmpty || !context.mounted) return;
        _saveView(context, kanbanId, _editable(view)..name = name.trim(), label: 'Rename view');
      case 'duplicate':
        _duplicateView(context, kanbanId, view);
      case 'left' || 'right':
        final ids = [for (final v in kanban.views) v.id];
        final i = ids.indexOf(view.id), j = choice == 'left' ? i - 1 : i + 1;
        if (i < 0 || j < 0 || j >= ids.length) return;
        ids[i] = ids[j];
        ids[j] = view.id;
        ws.mutate(label: 'Move view', (p) => p.reorderKanbanViews(kanbanId, ids));
      case 'delete':
        _deleteView(context, kanbanId, view);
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

/// Opens the view's settings in the side panel; says when the view is
/// filtered or sorted.
class _SettingsButton extends StatelessWidget {
  const _SettingsButton({required this.view});
  final KanbanView view;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final project = ws.project;
    final filtered = view.filter.trim().isNotEmpty;
    Widget badge(IconData icon, String tip) => Tooltip(
      message: tip,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Icon(icon, size: 16, color: scheme.primary),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (filtered) badge(Icons.filter_alt_rounded, 'Filtered: ${view.filter}'),
        if (view.sort.isNotEmpty)
          badge(
            Icons.sort_rounded,
            'Sorted by ${view.sort.map((s) => '${project.propertyName(s.key)} ${s.descending ? '↓' : '↑'}').join(', ')}',
          ),
        if (view.group != null) badge(Icons.view_column_rounded, 'Grouped by ${project.propertyName(view.group!)}'),
        const SizedBox(width: 4),
        TextButton.icon(
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            backgroundColor: ws.panelTab == PanelTab.view ? scheme.secondaryContainer : null,
          ),
          onPressed: ws.showViewSettings,
          icon: const Icon(Icons.tune_rounded, size: 16),
          label: const Text('View settings'),
        ),
      ],
    );
  }
}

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
      return f == null ? null : ClippedText(f.title, style: small);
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
          Expanded(child: ClippedText(_plainTitle(view.group, g.key, g.title), maxLines: 2, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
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
                  key: ValueKey('lane/${lane.key}'),
                  id: 'lane/$kanbanId/${view.id}/${lane.key}',
                  title: _plainTitle(view.subgroup, lane.key, lane.title),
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

/// A swimlane: a header bar across the board, with its title and its count,
/// over its row of cells. Lanes start folded; one opened stays open while
/// the app runs.
class _Lane extends StatefulWidget {
  const _Lane({super.key, required this.id, required this.title, required this.color, required this.count, required this.child});
  final String id;
  final String title;
  final String? color;
  final int count;
  final Widget child;

  @override
  State<_Lane> createState() => _LaneState();
}

class _LaneState extends State<_Lane> {
  late bool _open = PageStorage.maybeOf(context)?.readState(context, identifier: widget.id) as bool? ?? false;

  void _toggle() {
    setState(() => _open = !_open);
    PageStorage.maybeOf(context)?.writeState(context, _open, identifier: widget.id);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = hexColor(widget.color);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Material(
              color: scheme.surfaceContainerHigh,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: InkWell(
                onTap: _toggle,
                child: Container(
                  decoration: color == null ? null : BoxDecoration(border: Border(left: BorderSide(color: color, width: 4))),
                  padding: EdgeInsets.fromLTRB(color == null ? 12 : 8, 11, 14, 11),
                  child: Row(
                    children: [
                      Icon(
                        _open ? Icons.expand_more_rounded : Icons.chevron_right_rounded,
                        size: 20,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: ClippedText(widget.title, maxLines: 1, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                      ),
                      const SizedBox(width: 10),
                      _countPill(scheme, widget.count),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_open) Padding(padding: const EdgeInsets.only(top: 8), child: widget.child),
        ],
      ),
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
    final field = project.schema.fieldOfDoc(a, key);
    if (field != null) return FieldEditor(artifact: a, field: field);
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
                child: ClippedText(ws.project.propertyName(key), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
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
            title: hasGroups ? _plainTitle(view.group, g.key, g.title) : null,
            color: g.color,
            count: {...g.cards}.length,
            onDrop: (data) => _dropInView(context, kanbanId, kanban, view, data, group: g.key, lane: g.lanes.first.key),
            children: [
              for (final (i, lane) in resolved.lanes.indexed)
                if (view.subgroup == null)
                  for (final id in g.lanes[i].cards) ?(ws.project.artifact(id) == null ? null : row(ws.project.artifact(id)!, g, lane.key))
                else if (g.lanes[i].cards.isNotEmpty || !view.hideEmpty)
                  _RowGroup(
                    title: _plainTitle(view.subgroup, lane.key, lane.title),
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
