import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/workspace.dart';
import '../dialogs.dart';
import '../document/markdown_view.dart';
import '../style.dart';

const _columnWidth = 290.0;

/// A Kanban board: columns of cards, each card an artifact. Order within a
/// column is priority. Drag cards between and within columns, or drag rows
/// in from the tree.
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
                  onPressed: () => _addColumn(context, kanban, after: kanban.columns.length),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add column'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addColumn(BuildContext context, Kanban kanban, {required int after}) async {
    final ws = WorkspaceScope.read(context);
    final title = await promptText(context, title: 'New column', hint: 'e.g. Maybe', action: 'Add');
    if (title == null || title.trim().isEmpty) return;
    final specs = <({String? id, String title})>[
      for (final c in kanban.columns) (id: c.id, title: c.title),
    ]..insert(after, (id: null, title: title.trim()));
    ws.mutate(label: 'Add column', (p) => p.setKanbanColumns(kanbanId, specs));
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
        for (final c in widget.kanban.columns) (id: c.id, title: c.id == column.id ? title.trim() : c.title),
      ]),
    );
  }

  Future<void> _delete() async {
    final ws = WorkspaceScope.read(context);
    if (widget.kanban.columns.length == 1) {
      ws.onError('A Kanban needs at least one column.');
      return;
    }
    if (column.cards.isNotEmpty) {
      final ok = await confirm(
        context,
        title: 'Delete "${column.title}"?',
        message: 'Its ${column.cards.length} card(s) move to the first remaining column.',
        action: 'Delete column',
      );
      if (!ok) return;
    }
    ws.mutate(
      label: 'Delete column',
      (p) => p.setKanbanColumns(widget.kanbanId, [
        for (final c in widget.kanban.columns)
          if (c.id != column.id) (id: c.id, title: c.title),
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
      // The new document goes in the Kanban's folder.
      final k = p.require(widget.kanbanId);
      final a = p.createArtifact(title: title.trim(), parent: k.parent);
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
                  child: InkWell(
                    onDoubleTap: _rename,
                    child: Text(
                      column.title,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                    ),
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
                    'add' => KanbanScreen(kanbanId: widget.kanbanId)._addColumn(
                      context,
                      widget.kanban,
                      after: widget.kanban.columns.indexOf(column) + 1,
                    ),
                    _ => _delete(),
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'rename', height: 34, child: Text('Rename')),
                    PopupMenuItem(value: 'add', height: 34, child: Text('Add a column after')),
                    PopupMenuItem(value: 'delete', height: 34, child: Text('Delete column')),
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
                      _slot(i, _Card(kanbanId: widget.kanbanId, artifact: cards[i])),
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
                              child: const Text('New note'),
                            ),
                            MenuItemButton(
                              leadingIcon: const Icon(Icons.library_add_outlined, size: 18),
                              onPressed: _addExisting,
                              child: const Text('Existing artifact…'),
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
  const _Card({required this.kanbanId, required this.artifact});
  final String kanbanId;
  final Artifact artifact;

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
        for (final t in const [BuiltInTag.question, BuiltInTag.parked, BuiltInTag.decided, BuiltInTag.dropped])
          PopupMenuItem(
            value: 'toggle:$t',
            height: 34,
            child: Row(
              children: [
                Icon(builtInTagIcon(t), size: 16, color: builtInTagColors[t]),
                const SizedBox(width: 10),
                Text(artifact.hasTag(t) ? 'Remove #$t' : 'Tag #$t'),
              ],
            ),
          ),
        const PopupMenuItem(value: 'remove', height: 34, child: Text('Remove from this Kanban')),
      ],
    );
    switch (choice) {
      case 'open':
        ws.open(artifact.id);
      case 'remove':
        ws.mutate(label: 'Remove card', (p) => p.removeFromKanban(kanbanId, artifact.id));
      case final String c when c.startsWith('toggle:'):
        final tag = c.substring(7);
        ws.mutate(
          label: 'Tag',
          (p) => p.updateArtifact(
            artifact.id,
            tags: artifact.hasTag(tag) ? ([...artifact.tags]..remove(tag)) : [...artifact.tags, tag],
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.read(context);
    final scheme = Theme.of(context).colorScheme;
    final parent = artifact.parent == null ? null : ws.project.artifact(artifact.parent!);
    final children = ws.project.children(artifact.id).length;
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
                  Padding(padding: const EdgeInsets.only(top: 2), child: artifactIcon(artifact, scheme, size: 15)),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      artifact.title,
                      style: titleStyleFor(
                        artifact,
                        const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.3),
                        scheme,
                      ),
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
              if (parent != null || artifact.tags.isNotEmpty || children > 0 || threads > 0)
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
                      for (final t in artifact.tags)
                        Text('#$t', style: TextStyle(fontSize: 11, color: scheme.primary)),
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
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final c in kanban.columns)
          Expanded(
            child: Container(
              margin: const EdgeInsets.all(4),
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${c.title} · ${c.cards.length}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  for (final id in c.cards.take(maxCards))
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
                          style: titleStyleFor(a, const TextStyle(fontSize: 11.5), scheme),
                        ),
                      ),
                  if (c.cards.length > maxCards)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('+${c.cards.length - maxCards} more', style: TextStyle(fontSize: 11, color: scheme.outline)),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
