import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/workspace.dart';
import '../dialogs.dart';
import '../document/markdown_view.dart';
import '../style.dart';

const _columnWidth = 290.0;

/// A Kanban board: columns of cards, each card an artifact. Order within a
/// column is priority. Drag cards between and within columns, or drag rows
/// in from the tree. A column tied to a tag fills itself with the documents
/// carrying it; dropping a card there tags it.
class KanbanScreen extends StatelessWidget {
  const KanbanScreen({super.key, required this.kanbanId});
  final String kanbanId;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final Kanban kanban;
    try {
      kanban = ws.project.readKanban(kanbanId);
    } on ProjectException catch (e) {
      return Center(child: Text(e.message));
    }

    return ColoredBox(
      color: scheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (kanban.columns.any((c) => c.isTied)) _ScopeBar(kanbanId: kanbanId, scope: kanban.scope),
          Expanded(
            child: Scrollbar(
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(14),
                children: [
                  for (final column in kanban.columns)
                    _Column(key: ValueKey(column.id), kanbanId: kanbanId, kanban: kanban, column: column),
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
              ),
            ),
          ),
        ],
      ),
    );
  }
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

/// What the tied columns draw from: a folder and/or a tag.
class _ScopeBar extends StatelessWidget {
  const _ScopeBar({required this.kanbanId, required this.scope});
  final String kanbanId;
  final KanbanScope scope;

  void _set(BuildContext context, {required String? folder, required String? tag}) =>
      WorkspaceScope.read(context).mutate(
        label: 'Kanban scope',
        (p) => p.setKanbanScope(kanbanId, folder: folder, tag: tag),
      );

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final folder = scope.folder == null ? null : ws.project.artifact(scope.folder!);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: Row(
        children: [
          Icon(Icons.filter_alt_outlined, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Text('Tied columns show documents', style: muted),
          const SizedBox(width: 4),
          PopupMenuButton<String?>(
            tooltip: 'Which folder',
            onSelected: (id) => _set(context, folder: id, tag: scope.tag),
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
          const SizedBox(width: 4),
          if (scope.tag case final tag?)
            TagChip(
              tag: tag,
              color: tagColor(ws.project, tag),
              dense: true,
              onDeleted: () => _set(context, folder: scope.folder, tag: null),
            )
          else
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () async {
                final tag = await pickTag(context);
                if (tag != null && context.mounted) _set(context, folder: scope.folder, tag: tag);
              },
              child: _Pill(icon: Icons.sell_outlined, label: 'with any tag'),
            ),
        ],
      ),
    );
  }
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
  const _Column({super.key, required this.kanbanId, required this.kanban, required this.column});

  final String kanbanId;
  final Kanban kanban;
  final KanbanColumn column;

  @override
  State<_Column> createState() => _ColumnState();
}

class _ColumnState extends State<_Column> {
  /// Card index a dragged card would land at, while hovering.
  int? _dropAt;

  KanbanColumn get column => widget.column;

  void _drop(String artifactId, int? index) {
    setState(() => _dropAt = null);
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
    final tag = await pickTag(context, exclude: widget.kanban.columnTags.toSet());
    if (tag == null || !mounted) return;
    final plain = column.cards.isNotEmpty && !column.isTied;
    if (plain) {
      final ok = await confirm(
        context,
        title: 'Tie "${column.title}" to #$tag?',
        message:
            'It will show every document tagged #$tag. Its ${column.cards.length} card(s) get the tag so they stay.',
        action: 'Tie',
      );
      if (!ok) return;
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
    final cards = [for (final id in column.cards) ?ws.project.artifact(id)];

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
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: InkWell(
                          onDoubleTap: _rename,
                          child: Text(
                            column.title,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                        ),
                      ),
                      if (column.tag case final tag?)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Tooltip(
                            message: 'Shows every document tagged #$tag',
                            child: TagChip(tag: tag, color: tagColor(ws.project, tag), dense: true),
                          ),
                        )
                      else if ((column.field == 'status' ? _statusOption(ws.project, widget.kanban, column.value!) : null)
                          case final status?)
                        Padding(padding: const EdgeInsets.only(left: 6), child: StatusBadge(status: status))
                      else if (column.isTied)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text(
                            tieLabel(ws.project, widget.kanban, column),
                            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                          ),
                        ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text('${cards.length}', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                ),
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
                      const PopupMenuItem(value: 'tie', height: 34, child: Text('Tie to a tag…')),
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
                      _slot(i, _Card(kanbanId: widget.kanbanId, artifact: cards[i], column: column.isTied ? column : null)),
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
  const _Card({required this.kanbanId, required this.artifact, this.column});
  final String kanbanId;
  final Artifact artifact;

  /// The column it is in, when that column is tied.
  final KanbanColumn? column;

  String? get tag => column?.tag;

  String? _snippet() {
    final doc = MarkdownDoc(artifact.body);
    for (final b in doc.blocks) {
      if (b.type == BlockType.paragraph || b.type == BlockType.listItem || b.type == BlockType.quote) {
        final text = withoutAnchors(doc.blockText(b))
            .replaceAll(RegExp(r'\*\*|__|`|^\s*([-*+>]|\d+\.)\s+', multiLine: true), '')
            .replaceAll(RegExp(r'\[\[[a-z0-9]+(?:#\^?[A-Za-z0-9-]+)?\|([^\]]*)\]\]'), r'$1')
            .replaceAll('\n', ' ')
            .trim();
        if (text.isNotEmpty) return text;
      }
    }
    return null;
  }

  Future<void> _menu(BuildContext context, Offset at) async {
    final ws = WorkspaceScope.read(context);
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        const PopupMenuItem(value: 'open', height: 34, child: Text('Open')),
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

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.read(context);
    final scheme = Theme.of(context).colorScheme;
    final parent = artifact.parent == null ? null : ws.project.artifact(artifact.parent!);
    final children = ws.project.children(artifact.id).length;
    // The column's own tag would only repeat its header.
    final tags = [for (final t in artifact.tags) if (t != tag) t];
    final threads = ws.project.threadsFor(artifact.id).length;
    final snippet = _snippet();

    final card = Material(
      color: scheme.surfaceContainerLowest,
      elevation: 0.5,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => ws.open(artifact.id),
        onSecondaryTapUp: (d) => _menu(context, d.globalPosition),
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
              if (parent != null || tags.isNotEmpty || children > 0 || threads > 0)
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

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Draggable<String>(
        data: artifact.id,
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

/// Read-only summary of a Kanban (for embeds and board cards).
class KanbanPreview extends StatelessWidget {
  const KanbanPreview({super.key, required this.kanbanId, this.maxCards = 5});
  final String kanbanId;
  final int maxCards;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final Kanban kanban;
    try {
      kanban = ws.project.readKanban(kanbanId);
    } on ProjectException {
      return const SizedBox.shrink();
    }
    // Each column shows the cards that fit in the height it is given (a
    // card on a board can be small), then "+N more".
    const header = 19.0, card = 48.0, more = 21.0, chrome = 20.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        int fits(int count) {
          if (!constraints.hasBoundedHeight) return count.clamp(0, maxCards);
          final room = constraints.maxHeight - chrome - header;
          if (count * card <= room) return count.clamp(0, maxCards);
          return ((room - more) / card).floor().clamp(0, maxCards);
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final c in kanban.columns)
              Expanded(
                child: Container(
                  margin: const EdgeInsets.all(4),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: BorderRadius.circular(6)),
                  // Clipped rather than overflowing if a title wraps taller than
                  // the estimate.
                  child: ClipRect(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '${c.title} · ${c.cards.length}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                        for (final id in c.cards.take(fits(c.cards.length)))
                          if (ws.project.artifact(id) case final a?)
                            Container(
                              margin: const EdgeInsets.only(top: 4),
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerLowest,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                a.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: titleStyleFor(context, a, const TextStyle(fontSize: 11.5)),
                              ),
                            ),
                        if (c.cards.length > fits(c.cards.length))
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '+${c.cards.length - fits(c.cards.length)} more',
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              style: TextStyle(fontSize: 11, color: scheme.outline),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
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
