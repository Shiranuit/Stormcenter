import 'dart:io';
import 'dart:math' as math;

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../state/workspace.dart';
import '../board/board_screen.dart';
import '../dialogs.dart';
import '../media.dart';
import '../fields.dart';
import '../filter_editor.dart';
import '../document/document_view.dart';
import '../document/markdown_view.dart';
import '../style.dart';
import '../clipped_text.dart';

part 'kanban_views_ui.dart';

const _columnWidth = kanbanColumnWidth;

/// A Kanban board: columns of cards, each card an artifact. Order within a
/// column is priority. Drag cards between and within columns, or drag rows
/// in from the tree. A column tied to a value (a status, a field's option,
/// a tag) fills itself with the documents carrying it; dropping a card
/// there gives it the value.
/// How much a Kanban's columns scale down to fit [width] (at most 1), as
/// its preview draws it where the width is fixed (in a document's page).
/// A whiteboard card draws it at board scale instead.
double kanbanFitScale(Kanban kanban, double width) {
  const gap = 12.0, pad = 10.0;
  final natural = kanban.columns.length * (_columnWidth + gap) - gap + 2 * pad;
  return natural <= 0 || !width.isFinite ? 1.0 : math.min(1.0, width / natural);
}

class KanbanScreen extends StatefulWidget {
  const KanbanScreen({super.key, required this.kanbanId, this.inPlace = false});
  final String kanbanId;

  /// Used in place on a whiteboard card: only the columns, laid out as the
  /// card's preview (the scope bar stays on the Kanban's own page).
  final bool inPlace;

  @override
  State<KanbanScreen> createState() => _KanbanScreenState();
}

class _KanbanScreenState extends State<KanbanScreen> {
  String get kanbanId => widget.kanbanId;
  bool get inPlace => widget.inPlace;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final Kanban kanban;
    final KanbanView view;
    final ViewGroups resolved;
    try {
      kanban = ws.project.readKanban(kanbanId);
      view = kanban.view(ws.kanbanViews[kanbanId] ?? '') ?? kanban.views.firstOrNull ?? KanbanViews.columnsView();
      resolved = ws.project.resolveViewOf(kanbanId, kanban, view);
    } on ProjectException catch (e) {
      return Center(child: Text(e.message));
    }
    // The Kanban's own columns, as they are (filtered, sorted): the full
    // column tools (rename, tie, add a card). Otherwise groups of a view.
    final plain = view.layout == KanbanLayout.board && view.group == null && view.subgroup == null && view.source == KanbanSource.board;
    final Widget body;
    if (!plain) {
      body = view.layout == KanbanLayout.board
          ? _ViewBoard(kanbanId: kanbanId, kanban: kanban, resolved: resolved)
          : _ViewRows(kanbanId: kanbanId, kanban: kanban, resolved: resolved);
    } else {
      final shown = {for (final g in resolved.groups) g.key: g.cards};
      final filtered = view.filter.trim().isNotEmpty || view.sort.isNotEmpty;
      body = _ColumnsScroll(
        pan: !inPlace,
        padding: inPlace ? 10 : 14,
        children: [
          for (final column in kanban.columns)
            if (shown[column.id] case final cards?)
              _Column(
                key: ValueKey(column.id),
                kanbanId: kanbanId,
                kanban: kanban,
                column: column,
                shown: filtered ? cards : null,
                properties: view.properties.isEmpty ? null : view.properties,
              ),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Align(
              alignment: Alignment.topLeft,
              child: OutlinedButton.icon(
                onPressed: () => addColumn(context, kanbanId, kanban, after: kanban.columns.length),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add column'),
              ),
            ),
          ),
        ],
      );
    }

    return ColoredBox(
      color: scheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!inPlace) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 16, 0),
              child: _ViewTabs(
                kanbanId: kanbanId,
                kanban: kanban,
                current: view,
                onSelect: (id) => setState(() => ws.kanbanViews[kanbanId] = id),
              ),
            ),
            _ScopeBar(kanbanId: kanbanId, kanban: kanban),
            _ViewBar(kanbanId: kanbanId, kanban: kanban, view: view),
          ],
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// The columns side by side, scrolled sideways, with a scrollbar on their
/// own controller (a scrollbar without one looks for the primary scroll
/// controller, which a sideways list doesn't use). The mouse wheel scrolls
/// sideways where no column scrolls itself (between columns, or over a
/// short one), and with [pan] a middle-drag pans the columns (on a board,
/// a middle-drag pans the board).
class _ColumnsScroll extends StatefulWidget {
  const _ColumnsScroll({required this.children, this.padding = 14, this.pan = true});
  final List<Widget> children;
  final double padding;
  final bool pan;

  @override
  State<_ColumnsScroll> createState() => _ColumnsScrollState();
}

class _ColumnsScrollState extends State<_ColumnsScroll> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _panning = false;

  void _scrollBy(double dx) {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    _scroll.jumpTo((pos.pixels + dx).clamp(pos.minScrollExtent, pos.maxScrollExtent));
  }

  /// The wheel, when no column took it: its vertical turn scrolls sideways.
  void _onSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || !_scroll.hasClients || _scroll.position.maxScrollExtent <= 0) return;
    final d = e.scrollDelta.dx != 0 ? e.scrollDelta.dx : e.scrollDelta.dy;
    if (d == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (_) => _scrollBy(d));
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: _onSignal,
    onPointerDown: (e) {
      if (widget.pan && e.buttons & kMiddleMouseButton != 0) setState(() => _panning = true);
    },
    onPointerMove: (e) {
      if (_panning) _scrollBy(-e.delta.dx);
    },
    onPointerUp: (_) {
      if (_panning) setState(() => _panning = false);
    },
    onPointerCancel: (_) {
      if (_panning) setState(() => _panning = false);
    },
    child: MouseRegion(
      cursor: _panning ? SystemMouseCursors.grabbing : MouseCursor.defer,
      child: Scrollbar(
        controller: _scroll,
        child: ListView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.all(widget.padding),
          children: widget.children,
        ),
      ),
    ),
  );
}

/// The columns as they are, as specs for [Project.setKanbanColumns].
List<KanbanColumnSpec> _specs(Kanban kanban) => [
  for (final c in kanban.columns) (id: c.id, title: c.title, tag: c.tie),
];

Future<void> addColumn(BuildContext context, String kanbanId, Kanban kanban, {required int after}) async {
  final ws = WorkspaceScope.read(context);
  final title = await promptText(context, title: 'New column', hint: 'e.g. Maybe', action: 'Add');
  if (title == null || title.trim().isEmpty) return;
  final specs = _specs(kanban)..insert(after, (id: null, title: title.trim(), tag: null));
  ws.mutate(label: 'Add column', (p) => p.setKanbanColumns(kanbanId, specs));
}

/// What the tied columns draw from (a folder, a tag, a type), and a way to
/// fill the columns from a status or a field.
class _ScopeBar extends StatelessWidget {
  const _ScopeBar({required this.kanbanId, required this.kanban});
  final String kanbanId;
  final Kanban kanban;

  KanbanScope get scope => kanban.scope;

  void _set(BuildContext context, {required String? folder, required String? tag, required String? type}) =>
      WorkspaceScope.read(context).mutate(
        label: 'Kanban scope',
        (p) => p.setKanbanScope(kanbanId, folder: folder, tag: tag, type: type),
      );

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final schema = ws.project.schema;
    final folder = scope.folder == null ? null : ws.project.artifact(scope.folder!);
    final type = schema.type(scope.type);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final tied = kanban.columns.any((c) => c.isTied);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (tied) ...[
            Icon(Icons.filter_alt_outlined, size: 16, color: scheme.onSurfaceVariant),
            const SizedBox(width: 2),
            Text('Tied columns show documents', style: muted),
            PopupMenuButton<String?>(
              tooltip: 'Which folder',
              onSelected: (id) => _set(context, folder: id, tag: scope.tag, type: scope.type),
              itemBuilder: (_) => [
                for (final place in placesIn(ws.project))
                  PopupMenuItem(
                    value: place.id,
                    height: 32,
                    child: Padding(
                      padding: EdgeInsets.only(left: place.depth * 14.0),
                      child: Row(
                        children: [
                          Icon(place.icon, size: 16, color: scheme.onSurfaceVariant),
                          const SizedBox(width: 8),
                          Text(place.id == null ? 'Anywhere in the project' : place.label),
                        ],
                      ),
                    ),
                  ),
              ],
              child: _Pill(
                icon: folder == null ? Icons.public_rounded : Icons.folder_outlined,
                label: folder == null ? 'anywhere' : 'in ${folder.title}',
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Which type',
              onSelected: (t) => _set(context, folder: scope.folder, tag: scope.tag, type: t.isEmpty ? null : t),
              itemBuilder: (_) => [
                const PopupMenuItem(value: '', height: 32, child: Text('Of any type')),
                for (final t in schema.types.values)
                  PopupMenuItem(
                    value: t.key,
                    height: 32,
                    child: Row(
                      children: [
                        Icon(iconNamed(t.icon) ?? Icons.label_outline_rounded, size: 16, color: hexColor(t.color)),
                        const SizedBox(width: 8),
                        Text(t.name),
                      ],
                    ),
                  ),
              ],
              child: _Pill(
                icon: type == null ? Icons.category_outlined : iconNamed(type.icon) ?? Icons.label_outline_rounded,
                label: type == null ? 'of any type' : '${type.name.toLowerCase()}s only',
              ),
            ),
            if (scope.tag case final tag?)
              TagChip(
                tag: tag,
                color: tagColor(ws.project, tag),
                dense: true,
                onDeleted: () => _set(context, folder: scope.folder, tag: null, type: scope.type),
              )
            else
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () async {
                  final tag = await pickTag(context);
                  if (tag != null && context.mounted) _set(context, folder: scope.folder, tag: tag, type: scope.type);
                },
                child: const _Pill(icon: Icons.sell_outlined, label: 'with any tag'),
              ),
            const SizedBox(width: 12),
          ],
          PopupMenuButton<String>(
            tooltip: 'One column for each value of a status or a field',
            onSelected: (by) => _groupBy(context, by),
            itemBuilder: (_) => [
              for (final t in schema.types.values.where((t) => t.statuses.isNotEmpty))
                PopupMenuItem(value: 'status:${t.key}', height: 34, child: Text('${t.name} status')),
              for (final f in schema.fields.values.where((f) => f.isChoice && f.options.isNotEmpty))
                PopupMenuItem(value: 'field:${f.key}', height: 34, child: Text(f.name)),
              const PopupMenuItem(value: 'type', height: 34, child: Text('Type')),
            ],
            child: const _Pill(icon: Icons.view_column_outlined, label: 'Columns from…'),
          ),
        ],
      ),
    );
  }

  /// One tied column per value of [by] (`status:<type>`, `field:<key>` or
  /// `type`), in order, then the plain columns as they were. Columns
  /// already tied to one of the values keep their order of cards.
  void _groupBy(BuildContext context, String by) {
    final ws = WorkspaceScope.read(context);
    final schema = ws.project.schema;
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
        tag: scope.tag,
        // Statuses belong to a type; grouping by type shows every type.
        type: statusOf?.key ?? (field == null ? null : scope.type),
      );
      p.setKanbanColumns(kanbanId, specs);
    });
  }
}

/// Asks what a column shows: a status, a choice field's option, a type or a
/// tag. The answer is a tie as [Project.setKanbanColumns] reads it
/// (`status:open`, `priority:P1`, `combat`).
Future<String?> pickTie(BuildContext context, Kanban kanban) async {
  final ws = WorkspaceScope.read(context);
  final schema = ws.project.schema;
  final scheme = Theme.of(context).colorScheme;
  final used = {for (final c in kanban.columns) ?c.tie};
  final scoped = schema.type(kanban.scope.type);
  const aTag = '\u0000tag';
  final section = TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: scheme.onSurfaceVariant);
  final choice = await showDialog<String>(
    context: context,
    builder: (dialogContext) {
      Widget header(String text) =>
          Padding(padding: const EdgeInsets.fromLTRB(24, 12, 24, 2), child: Text(text.toUpperCase(), style: section));
      Widget option(String tie, Widget leading, String name, {String? description}) => used.contains(tie)
          ? const SizedBox.shrink()
          : SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, tie),
              child: Row(
                children: [
                  SizedBox(width: 18, child: Center(child: leading)),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name),
                        if (description != null)
                          Text(description, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ],
              ),
            );
      Widget dot(Color? c) => Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: c ?? scheme.outline)),
      );
      return SimpleDialog(
        title: const Text('Show in this column'),
        children: [
          for (final t in [?scoped, if (scoped == null) ...schema.types.values.where((t) => t.statuses.isNotEmpty)]) ...[
            header(scoped == null ? '${t.name} status' : 'Status'),
            for (final s in t.statuses)
              option(
                'status:${s.value}',
                Icon(statusIcon(s), size: 16, color: statusColor(s, scheme)),
                s.name,
                description: s.description,
              ),
          ],
          for (final f in schema.fields.values.where((f) => f.isChoice && f.options.isNotEmpty)) ...[
            header(f.name),
            for (final o in f.options) option('${f.key}:${o.value}', dot(hexColor(o.color)), o.name, description: o.description),
          ],
          if (scoped == null) ...[
            header('Type'),
            for (final t in schema.types.values)
              option('type:${t.key}', Icon(iconNamed(t.icon) ?? Icons.label_outline_rounded, size: 16, color: hexColor(t.color)), t.name),
          ],
          header('Tag'),
          option(aTag, const Icon(Icons.sell_outlined, size: 16), 'A tag…'),
        ],
      );
    },
  );
  if (choice != aTag) return choice;
  if (!context.mounted) return null;
  return pickTag(context, exclude: kanban.columnTags.toSet());
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 5),
          Text(label, style: const TextStyle(fontSize: 12.5)),
          Icon(Icons.arrow_drop_down_rounded, size: 16, color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

class _Column extends StatefulWidget {
  const _Column({super.key, required this.kanbanId, required this.kanban, required this.column, this.shown, this.properties});

  final String kanbanId;
  final Kanban kanban;
  final KanbanColumn column;

  /// The cards a view shows of it (filtered, sorted); null for all, in
  /// the column's order.
  final List<String>? shown;

  /// The properties a view's cards show; null for the usual badges.
  final List<String>? properties;

  @override
  State<_Column> createState() => _ColumnState();
}

class _ColumnState extends State<_Column> {
  /// Card index a dragged card would land at, while hovering.
  int? _dropAt;

  KanbanColumn get column => widget.column;

  void _drop(String artifactId, int? index) {
    setState(() => _dropAt = null);
    // Shown filtered or sorted: land before the card shown there.
    if (widget.shown case final shown? when index != null) {
      final before = index < shown.length ? shown[index] : null;
      final at = before == null ? -1 : column.cards.indexOf(before);
      index = at < 0 ? null : at;
    }
    final ws = WorkspaceScope.read(context);
    final already = widget.kanban.columnOf(artifactId) != null;
    ws.mutate(
      label: already ? 'Move card' : 'Add card',
      (p) => p.placeOnKanban(widget.kanbanId, artifactId, column: column.id, index: index),
    );
  }

  Future<void> _rename() async {
    final ws = WorkspaceScope.read(context);
    final title = await promptText(context, title: 'Rename column', initial: column.title, action: 'Rename');
    if (title == null || title.trim().isEmpty) return;
    ws.mutate(
      label: 'Rename column',
      (p) => p.setKanbanColumns(widget.kanbanId, [
        for (final c in widget.kanban.columns)
          (id: c.id, title: c.id == column.id ? title.trim() : c.title, tag: c.tie),
      ]),
    );
  }

  Future<void> _tie() async {
    final ws = WorkspaceScope.read(context);
    final tag = await pickTie(context, widget.kanban);
    if (tag == null || !mounted) return;
    final plain = column.cards.isNotEmpty && !column.isTied;
    if (plain) {
      final what = tieLabel(ws.project, widget.kanban, _columnFor(ws.project, tag));
      final ok = await confirm(
        context,
        title: 'Tie "${column.title}" to $what?',
        message: 'It will show every document with $what. Its ${column.cards.length} card(s) get it so they stay.',
        action: 'Tie',
      );
      if (!ok || !mounted) return;
    }
    ws.mutate(
      label: 'Tie column',
      (p) => p.setKanbanColumns(widget.kanbanId, [
        for (final c in widget.kanban.columns) (id: c.id, title: c.title, tag: c.id == column.id ? tag : c.tie),
      ]),
    );
  }

  void _untie() => WorkspaceScope.read(context).mutate(
    label: 'Untie column',
    (p) => p.setKanbanColumns(widget.kanbanId, [
      for (final c in widget.kanban.columns) (id: c.id, title: c.title, tag: c.id == column.id ? null : c.tie),
    ]),
  );

  Future<void> _delete() async {
    final ws = WorkspaceScope.read(context);
    if (widget.kanban.columns.length == 1) {
      ws.onError('A Kanban needs at least one column.');
      return;
    }
    if (column.cards.isNotEmpty) {
      final hasPlain = widget.kanban.columns.any((c) => c.id != column.id && !c.isTied);
      final ok = await confirm(
        context,
        title: 'Delete "${column.title}"?',
        message: column.isTied
            ? 'Its ${column.cards.length} document(s) keep their ${tieLabel(ws.project, widget.kanban, column)}.'
            : hasPlain
            ? 'Its ${column.cards.length} card(s) move to the first remaining untied column.'
            : 'Its ${column.cards.length} card(s) leave this Kanban.',
        action: 'Delete column',
      );
      if (!ok) return;
    }
    ws.mutate(
      label: 'Delete column',
      (p) => p.setKanbanColumns(widget.kanbanId, [
        for (final c in _specs(widget.kanban))
          if (c.id != column.id) c,
      ]),
    );
  }

  Future<void> _addExisting() async {
    final ws = WorkspaceScope.read(context);
    final picked = await showDialog<String>(
      context: context,
      builder: (dialogContext) => WorkspaceScope(
        workspace: ws,
        child: Dialog(
          alignment: const Alignment(0, -0.6),
          child: SizedBox(
            width: 600,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: ArtifactSearch(
                hint: 'Add a card to "${column.title}"…',
                exclude: {widget.kanbanId, for (final c in widget.kanban.columns) ...c.cards},
                onPick: (hit) => Navigator.pop(dialogContext, hit.artifact.id),
              ),
            ),
          ),
        ),
      ),
    );
    if (picked != null) _drop(picked, null);
  }

  Future<void> _addNew() async {
    final ws = WorkspaceScope.read(context);
    final title = await promptText(context, title: 'New card in "${column.title}"', hint: 'Idea', action: 'Create');
    if (title == null || title.trim().isEmpty) return;
    ws.mutate(label: 'New card', (p) {
      // The new document goes in the folder the Kanban shows, else its own.
      final a = p.createArtifact(
        title: title.trim(),
        parent: widget.kanban.scope.folder ?? p.require(widget.kanbanId).parent,
      );
      p.placeOnKanban(widget.kanbanId, a.id, column: column.id);
    });
  }

  Widget _slot(int index, Widget child) => DragTarget<String>(
    onWillAcceptWithDetails: (d) => d.data != widget.kanbanId,
    onMove: (_) {
      if (_dropAt != index) setState(() => _dropAt = index);
    },
    onLeave: (_) {
      if (_dropAt == index) setState(() => _dropAt = null);
    },
    onAcceptWithDetails: (d) => _drop(d.data, index),
    builder: (context, candidates, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_dropAt == index)
          Container(
            height: 3,
            margin: const EdgeInsets.only(bottom: 4),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        child,
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final cards = [for (final id in widget.shown ?? column.cards) ?ws.project.artifact(id)];

    return Container(
      width: _columnWidth,
      margin: const EdgeInsets.only(right: 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 4, 2),
            child: Row(
              children: [
                Expanded(child: _columnTitle(context, ws.project, widget.kanban, column, onRename: _rename)),
                _countPill(scheme, cards.length),
                PopupMenuButton<String>(
                  tooltip: 'Column',
                  iconSize: 18,
                  icon: const Icon(Icons.more_horiz_rounded),
                  onSelected: (v) => switch (v) {
                    'rename' => _rename(),
                    'tie' => _tie(),
                    'untie' => _untie(),
                    'add' => addColumn(
                      context,
                      widget.kanbanId,
                      widget.kanban,
                      after: widget.kanban.columns.indexOf(column) + 1,
                    ),
                    _ => _delete(),
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'rename', height: 34, child: Text('Rename')),
                    if (column.isTied)
                      PopupMenuItem(
                        value: 'untie',
                        height: 34,
                        child: Text('Untie from ${tieLabel(ws.project, widget.kanban, column)}'),
                      )
                    else
                      const PopupMenuItem(value: 'tie', height: 34, child: Text('Tie to…')),
                    const PopupMenuItem(value: 'add', height: 34, child: Text('Add a column after')),
                    const PopupMenuItem(value: 'delete', height: 34, child: Text('Delete column')),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: DragTarget<String>(
              onWillAcceptWithDetails: (d) => d.data != widget.kanbanId,
              onAcceptWithDetails: (d) => _drop(d.data, null),
              builder: (context, candidates, _) => Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: candidates.isNotEmpty && _dropAt == null
                      ? Border.all(color: scheme.primary.withValues(alpha: 0.5))
                      : null,
                ),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  children: [
                    for (var i = 0; i < cards.length; i++)
                      _slot(
                        i,
                        _Card(
                          kanbanId: widget.kanbanId,
                          artifact: cards[i],
                          column: column.isTied ? column : null,
                          properties: widget.properties,
                        ),
                      ),
                    _slot(
                      cards.length,
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: MenuAnchor(
                          builder: (context, controller, _) => TextButton.icon(
                            style: TextButton.styleFrom(
                              alignment: Alignment.centerLeft,
                              foregroundColor: scheme.onSurfaceVariant,
                            ),
                            onPressed: () => controller.isOpen ? controller.close() : controller.open(),
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Add card'),
                          ),
                          menuChildren: [
                            MenuItemButton(
                              leadingIcon: const Icon(Icons.note_add_outlined, size: 18),
                              onPressed: _addNew,
                              child: const Text('New document'),
                            ),
                            MenuItemButton(
                              leadingIcon: const Icon(Icons.library_add_outlined, size: 18),
                              onPressed: _addExisting,
                              child: const Text('Existing one…'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    super.key,
    required this.kanbanId,
    required this.artifact,
    this.column,
    this.interactive = true,
    this.properties,
    this.dragData,
  });
  final String kanbanId;
  final Artifact artifact;

  /// The properties a view shows on its cards, in place of the usual
  /// folder, tags and badges; null for those.
  final List<String>? properties;

  /// What a drag carries: the artifact's id, or where in a view it is.
  final Object? dragData;

  /// False for a picture of the card (a Kanban drawn on a whiteboard):
  /// it can't be clicked or dragged.
  final bool interactive;

  /// The column it is in, when that column is tied.
  final KanbanColumn? column;

  String? get tag => column?.tag;

  String? _snippet(Project project) {
    final doc = MarkdownDoc(artifact.body);
    for (final b in doc.blocks) {
      if (b.type == BlockType.paragraph || b.type == BlockType.listItem || b.type == BlockType.quote) {
        final text = withoutAnchors(doc.blockText(b))
            .replaceAll(RegExp(r'\*\*|__|`|^\s*([-*+>]|\d+\.)\s+', multiLine: true), '')
            // A link reads as its label; one without a label as its title.
            .replaceAllMapped(
              RegExp(r'\[\[([a-z0-9]+)(?:#\^?[A-Za-z0-9-]+)?(?:\|([^\]]*))?\]\]'),
              (m) => m[2] ?? project.artifact(m[1]!)?.title ?? m[0]!,
            )
            .replaceAll('\n', ' ')
            .trim();
        if (text.isNotEmpty) return text;
      }
    }
    return null;
  }

  /// Opens the card as on a whiteboard: a document (or a file) in a window
  /// over the Kanban, a folder, whiteboard or Kanban as the page.
  void _show(BuildContext context, Workspace ws) {
    switch (artifact.kind) {
      case ArtifactKind.folder || ArtifactKind.board || ArtifactKind.kanban:
        ws.open(artifact.id);
      default:
        showArtifactWindow(context, artifact.id);
    }
  }

  Future<void> _menu(BuildContext context, Offset at) async {
    final ws = WorkspaceScope.read(context);
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        const PopupMenuItem(value: 'open', height: 34, child: Text('Open as the page')),
        for (final m in statusMoves(ws.project.schema, artifact))
          PopupMenuItem(
            value: m.value,
            height: 34,
            child: Row(
              children: [
                Icon(statusMoveIcon(m), size: 16, color: statusMoveColor(m, Theme.of(context).colorScheme)),
                const SizedBox(width: 10),
                Text(m.label),
              ],
            ),
          ),
        // A status or a type can't just be taken off.
        if (column?.field != 'status' && column?.field != 'type')
          PopupMenuItem(
            value: 'remove',
            height: 34,
            child: Text(switch (column) {
              null => 'Remove from this Kanban',
              final c when c.tag != null => 'Remove #${c.tag} (leaves this Kanban)',
              final c => 'Clear ${ws.project.schema.fields[c.field]?.name ?? c.field} (leaves this Kanban)',
            }),
          ),
      ],
    );
    switch (choice) {
      case 'open':
        ws.open(artifact.id);
      case 'remove':
        ws.mutate(label: 'Remove card', (p) => p.removeFromKanban(kanbanId, artifact.id));
      case final String c when applyStatusMove(ws, artifact.id, c):
        break;
    }
  }

  /// What a card that isn't a page shows under its title: its picture, its
  /// first frame or page, or a whiteboard or Kanban drawn small. A card
  /// drawn inside a preview shows no whiteboard or Kanban of its own, so
  /// previews never nest without end.
  Widget? _preview(BuildContext context, Workspace ws) {
    final file = artifact.file == null ? null : p.join(ws.project.root, artifact.file!);
    final exists = file != null && File(file).existsSync();
    final Widget? view = switch (artifact.kind) {
      ArtifactKind.image when exists => ScreenImage(File(file), fit: BoxFit.cover, width: double.infinity, height: 140),
      ArtifactKind.pdf when exists => SizedBox(height: 160, child: PdfThumbnail(path: file)),
      ArtifactKind.video when exists => SizedBox(height: 150, child: MediaPlayer(path: file, audioOnly: false, controls: false)),
      ArtifactKind.audio when exists => MediaPlayer(path: file, audioOnly: true),
      ArtifactKind.web when artifact.url != null => Row(
        children: [
          Icon(Icons.public_rounded, size: 14, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              Uri.tryParse(artifact.url!)?.host ?? artifact.url!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
      ArtifactKind.board when interactive => BoardPreview(artifact: artifact, ancestors: {kanbanId}, height: 170),
      ArtifactKind.kanban when interactive && artifact.id != kanbanId => SizedBox(
        height: 170,
        child: KanbanPreview(kanbanId: artifact.id, maxCards: 3),
      ),
      _ => null,
    };
    if (view == null) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: ClipRRect(borderRadius: BorderRadius.circular(5), child: view),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.read(context);
    final scheme = Theme.of(context).colorScheme;
    final parent = artifact.parent == null ? null : ws.project.artifact(artifact.parent!);
    final children = ws.project.children(artifact.id).length;
    // The column's own tag would only repeat its header.
    final tags = [for (final t in artifact.tags) if (t != tag) t];
    final badges = cardFieldBadges(ws.project.schema, artifact, skip: column?.field);
    final threads = ws.project.threadsFor(artifact.id).length;
    final snippet = _snippet(ws.project);

    final card = Material(
      color: scheme.surfaceContainerLowest,
      elevation: 0.5,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: interactive ? () => _show(context, ws) : null,
        onSecondaryTapUp: interactive ? (d) => _menu(context, d.globalPosition) : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(padding: const EdgeInsets.only(top: 2), child: artifactIcon(context, artifact, size: 15)),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      artifact.title,
                      style: titleStyleFor(context, artifact,
                        const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.3)),
                    ),
                  ),
                ],
              ),
              ?_preview(context, ws),
              if (snippet != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    snippet,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, height: 1.35, color: scheme.onSurfaceVariant),
                  ),
                ),
              if (properties case final keys?)
                if ([for (final k in keys) ?_propertyValue(context, ws.project, artifact, k)] case final shown when shown.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: shown),
                  )
                else
                  const SizedBox.shrink()
              else if (parent != null || tags.isNotEmpty || badges.isNotEmpty || children > 0 || threads > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (parent != null && parent.id != kanbanId)
                        Text(
                          parent.title.length > 30 ? '${parent.title.substring(0, 29)}…' : parent.title,
                          style: TextStyle(fontSize: 11, color: scheme.outline),
                        ),
                      for (final t in tags)
                        Text('#$t', style: TextStyle(fontSize: 11, color: tagColor(ws.project, t))),
                      ...badges,
                      if (children > 0) _Count(icon: Icons.account_tree_outlined, n: children),
                      if (threads > 0) _Count(icon: Icons.mode_comment_outlined, n: threads),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    if (!interactive) return Padding(padding: const EdgeInsets.only(bottom: 6), child: card);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Draggable<Object>(
        data: dragData ?? artifact.id,
        feedback: SizedBox(
          width: _columnWidth - 16,
          child: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(8),
            child: Opacity(opacity: 0.95, child: card),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.35, child: card),
        child: card,
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({required this.icon, required this.n});
  final IconData icon;
  final int n;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.outline;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 2),
        Text('$n', style: TextStyle(fontSize: 11, color: color)),
      ],
    );
  }
}

/// A Kanban drawn as it looks on its own page, read-only (for embeds and
/// whiteboard cards): the same columns, headers and cards, scaled down to
/// the width it is given. Given a height, the columns fill it and each
/// shows the cards that fit, then "+N more"; without one, each shows up to
/// [maxCards].
class KanbanPreview extends StatelessWidget {
  const KanbanPreview({
    super.key,
    required this.kanbanId,
    this.maxCards = 5,
    this.fit = true,
    this.view,
    this.counts = false,
    this.title,
  });
  final String kanbanId;

  /// With [counts], a heading drawn above the tiles, at their scale.
  final String? title;
  final int maxCards;

  /// Scale the columns down to fit the width, else draw them at their size
  /// and clip what doesn't fit (a whiteboard card: a window at board scale).
  final bool fit;

  /// The view shown (an id); null: the Kanban's first, or its columns.
  final String? view;

  /// Only each group's title and count.
  final bool counts;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final project = ws.project;
    final Kanban kanban;
    final ViewGroups resolved;
    try {
      kanban = project.readKanban(kanbanId);
      KanbanView v;
      try {
        v = project.viewOf(kanban, view);
      } on ProjectException {
        v = project.viewOf(kanban, null);
      }
      resolved = project.resolveViewOf(kanbanId, kanban, v);
    } on ProjectException {
      return const SizedBox.shrink();
    }
    final groups = resolved.groups;
    if (groups.isEmpty) return const SizedBox.shrink();
    if (counts) return _counts(context, project, kanban, groups);
    const gap = 12.0, pad = 10.0;
    const width = _columnWidth;
    final natural = groups.length * (width + gap) - gap + 2 * pad;
    KanbanColumn? columnOf(ViewGroup g) => g.column == null ? null : kanban.columns.where((c) => c.id == g.column).firstOrNull;
    Widget title(ViewGroup g) {
      if (columnOf(g) case final c?) return _columnTitle(context, project, kanban, c);
      final color = g.color == null ? null : Color(int.parse('ff${g.color!.substring(1)}', radix: 16));
      return Row(
        children: [
          if (color != null) ...[
            Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: ClippedText(
              g.title.isEmpty ? 'None' : g.title,
              maxLines: 2,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
          ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.hasBoundedHeight;
        // Narrower than the page's columns: everything scales down alike.
        final scale = fit && constraints.hasBoundedWidth && natural > 0
            ? math.min(1.0, constraints.maxWidth / natural)
            : 1.0;
        Widget column(ViewGroup g) {
          final cards = [for (final id in g.cards.toSet()) ?project.artifact(id)];
          final c = columnOf(g);
          return Container(
            width: width,
            decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: BorderRadius.circular(10)),
            child: Column(
              mainAxisSize: bounded ? MainAxisSize.max : MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 10, 6),
                  child: Row(
                    children: [
                      Expanded(child: title(g)),
                      _countPill(scheme, cards.length),
                    ],
                  ),
                ),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                    child: FitColumn(
                      limit: bounded ? null : maxCards,
                      moreStyle: TextStyle(fontSize: 12, color: scheme.outline),
                      children: [
                        for (final a in cards)
                          _Card(
                            kanbanId: kanbanId,
                            artifact: a,
                            column: c != null && c.isTied ? c : null,
                            interactive: false,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        final row = Padding(
          padding: const EdgeInsets.all(pad),
          child: Row(
            crossAxisAlignment: bounded ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, g) in groups.indexed) ...[if (i > 0) const SizedBox(width: gap), column(g)],
            ],
          ),
        );
        if (!fit && constraints.hasBoundedWidth && natural > constraints.maxWidth) {
          return ClipRect(
            child: OverflowBox(alignment: Alignment.topLeft, minWidth: natural, maxWidth: natural, child: row),
          );
        }
        if (scale >= 1) return Align(alignment: Alignment.topLeft, child: row);
        return ClipRect(
          child: FittedBox(
            fit: BoxFit.fitWidth,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: natural,
              height: bounded ? constraints.maxHeight / scale : null,
              child: row,
            ),
          ),
        );
      },
    );
  }

  /// Each group as a tile with its count, side by side across the whole
  /// width, the [title] above them: scaled as one to the height given, so
  /// a bigger card shows bigger numbers, readable zoomed out.
  Widget _counts(BuildContext context, Project project, Kanban kanban, List<ViewGroup> groups) {
    final scheme = Theme.of(context).colorScheme;
    const gap = 12.0, pad = 10.0;
    final height = kanbanCountsHeight - 8;
    Color colorOf(ViewGroup g) {
      if (g.color case final c?) return Color(int.parse('ff${c.substring(1)}', radix: 16));
      final column = g.column == null ? null : kanban.columns.where((c) => c.id == g.column).firstOrNull;
      if (column?.field == 'status') {
        if (_statusOption(project, kanban, column!.value!) case final status?) return statusColor(status, scheme);
      }
      return scheme.primary;
    }

    Widget tile(ViewGroup g) {
      final color = colorOf(g);
      final count = {for (final id in g.cards) if (project.artifact(id) != null) id}.length;
      return Container(
        height: kanbanCountTileHeight,
        padding: const EdgeInsets.fromLTRB(14, 10, 12, 8),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(10),
          border: Border(left: BorderSide(color: color, width: 5)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              g.title.isEmpty ? 'None' : g.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: scheme.onSurface),
            ),
            const Spacer(),
            Text('$count', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w700, color: color, height: 1.05)),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // The scale the card's height allows, and so how wide the row is at
        // that scale: the tiles share it.
        final scale = constraints.hasBoundedHeight ? constraints.maxHeight / height : 1.0;
        final n = groups.length;
        final minimum = n * (120 + gap) - gap + 2 * pad;
        final logical = constraints.hasBoundedWidth && scale > 0
            ? math.max(constraints.maxWidth / scale, minimum)
            : n * (kanbanCountWidth + gap) - gap + 2 * pad;
        final tileWidth = (logical - 2 * pad - gap * (n - 1)) / n;
        final content = SizedBox(
          width: logical,
          height: height,
          child: Padding(
            padding: const EdgeInsets.all(pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null)
                  SizedBox(
                    height: kanbanCountTitleHeight,
                    child: Row(
                      children: [
                        Icon(Icons.view_kanban_outlined, size: 17, color: scheme.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            title!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                Row(
                  children: [
                    for (final (i, g) in groups.indexed) ...[
                      if (i > 0) const SizedBox(width: gap),
                      SizedBox(width: tileWidth, child: tile(g)),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
        if (!constraints.hasBoundedHeight || !constraints.hasBoundedWidth) return content;
        return FittedBox(fit: BoxFit.contain, alignment: Alignment.topLeft, child: content);
      },
    );
  }
}

/// A column's title as its header shows it, with what the column is tied
/// to (a tag, a status's icon, a field's value) when its title doesn't say.
Widget _columnTitle(BuildContext context, Project project, Kanban kanban, KanbanColumn column, {VoidCallback? onRename}) {
  final scheme = Theme.of(context).colorScheme;
  // The title has the line to itself (two if it needs them), what the
  // column is tied to goes under it: side by side, the tie squeezed the
  // title to a few letters.
  final title = ClippedText(column.title, maxLines: 2, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14));
  final Widget? tie;
  if (column.tag case final tag?) {
    tie = Tooltip(
      message: 'Shows every document tagged #$tag',
      child: TagChip(tag: tag, color: tagColor(project, tag), dense: true),
    );
  } else if ((column.field == 'status' ? _statusOption(project, kanban, column.value!) : null) case final status?) {
    // Titled after its status, the icon is enough, beside the title.
    if (status.name == column.title) {
      return Row(
        children: [
          Flexible(child: onRename == null ? title : InkWell(onDoubleTap: onRename, child: title)),
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Tooltip(
              message: 'Shows every document whose status is ${status.name}',
              child: Icon(statusIcon(status), size: 15, color: statusColor(status, scheme)),
            ),
          ),
        ],
      );
    }
    tie = StatusBadge(status: status);
  } else if (column.isTied && !_namedAfterTie(project, column)) {
    tie = Text(
      tieLabel(project, kanban, column),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
    );
  } else {
    tie = null;
  }
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      onRename == null ? title : InkWell(onDoubleTap: onRename, child: title),
      if (tie != null) Padding(padding: const EdgeInsets.only(top: 2), child: tie),
    ],
  );
}

/// How many cards a column holds, as its header shows it.
Widget _countPill(ColorScheme scheme, int n) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
  decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(8)),
  child: Text('$n', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
);

/// Lays its children out top to bottom, as many as fit in the height it is
/// given (and at most [limit]), then says how many more there are, in
/// [moreStyle]. Read-only: its children take no pointer events.
class FitColumn extends MultiChildRenderObjectWidget {
  const FitColumn({super.key, required super.children, required this.moreStyle, this.limit});
  final TextStyle moreStyle;
  final int? limit;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderFitColumn(moreStyle, limit, Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, RenderFitColumn renderObject) {
    renderObject
      ..moreStyle = moreStyle
      ..limit = limit
      ..textDirection = Directionality.of(context);
  }
}

class _FitParentData extends ContainerBoxParentData<RenderBox> {}

/// The render object of [FitColumn].
class RenderFitColumn extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _FitParentData>, RenderBoxContainerDefaultsMixin<RenderBox, _FitParentData> {
  RenderFitColumn(this._moreStyle, this._limit, this._textDirection);

  TextStyle _moreStyle;
  set moreStyle(TextStyle value) {
    if (value == _moreStyle) return;
    _moreStyle = value;
    markNeedsLayout();
  }

  int? _limit;
  set limit(int? value) {
    if (value == _limit) return;
    _limit = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  /// How many children show; the rest are counted in [_more].
  int _shown = 0;
  TextPainter? _more;
  double _moreTop = 0;

  /// How many children show.
  int get shown => _shown;

  /// The "+N more" line, when some don't.
  String? get moreLabel => _more?.plainText;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FitParentData) child.parentData = _FitParentData();
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final room = constraints.maxHeight;
    final heights = <double>[];
    var child = firstChild;
    while (child != null) {
      child.layout(BoxConstraints.tightFor(width: width), parentUsesSize: true);
      heights.add(child.size.height);
      child = childAfter(child);
    }
    final count = heights.length;
    final limit = math.min(count, _limit ?? count);
    final total = heights.take(limit).fold(0.0, (a, b) => a + b);
    TextPainter more(int n) =>
        TextPainter(text: TextSpan(text: '+$n more', style: _moreStyle), textDirection: _textDirection, maxLines: 1)
          ..layout(maxWidth: width);
    _more?.dispose();
    _more = null;
    if (limit == count && total <= room) {
      _shown = count;
    } else {
      // Leave room for the "+N more" line.
      final line = more(count).height + 4;
      var used = 0.0;
      _shown = 0;
      while (_shown < limit && used + heights[_shown] + line <= room) {
        used += heights[_shown];
        _shown++;
      }
      _more = more(count - _shown);
    }
    var y = 0.0;
    child = firstChild;
    for (var i = 0; child != null; i++) {
      (child.parentData! as _FitParentData).offset = Offset(0, y);
      if (i < _shown) y += heights[i];
      child = childAfter(child);
    }
    _moreTop = y + 4;
    final height = _more == null ? y : _moreTop + _more!.height;
    size = constraints.constrain(Size(width, height));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    var child = firstChild;
    for (var i = 0; child != null && i < _shown; i++) {
      context.paintChild(child, offset + (child.parentData! as _FitParentData).offset);
      child = childAfter(child);
    }
    _more?.paint(context.canvas, offset + Offset(2, _moreTop));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => false;

  @override
  void dispose() {
    _more?.dispose();
    super.dispose();
  }
}

/// Whether field-tied [column] is titled after the option it shows, so
/// saying the tie again adds nothing.
bool _namedAfterTie(Project project, KanbanColumn column) {
  final option = project.schema.fields[column.field]?.options.where((o) => o.value == column.value).firstOrNull;
  return column.title == column.value || (option != null && column.title == option.name);
}

/// What a tied [column] shows, in words: `#combat`, `Open`, `Priority P1`.
String tieLabel(Project project, Kanban kanban, KanbanColumn column) => switch (column.field) {
  null => '',
  'tags' => '#${column.value}',
  'status' => _statusOption(project, kanban, column.value!)?.name ?? column.value!,
  'type' => project.schema.type(column.value)?.name ?? column.value!,
  final f => '${project.schema.fields[f]?.name ?? f} ${column.value}',
};

/// The status [value] as the board's type defines it, else as the first
/// type that has it.
FieldOption? _statusOption(Project project, Kanban kanban, String value) =>
    project.schema.type(kanban.scope.type)?.status(value) ??
    project.schema.types.values.map((t) => t.status(value)).nonNulls.firstOrNull;

/// A column tied as [tie] says, for describing it.
KanbanColumn _columnFor(Project project, String tie) {
  final i = tie.indexOf(':');
  final field = i > 0 ? tie.substring(0, i) : null;
  if (field != null && (field == 'status' || field == 'type' || project.schema.fields.containsKey(field))) {
    return KanbanColumn(id: '', title: '', field: field, value: tie.substring(i + 1));
  }
  return KanbanColumn(id: '', title: '', tag: tie);
}
