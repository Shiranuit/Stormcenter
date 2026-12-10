import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

import '../state/workspace.dart';
import 'dialogs.dart';
import 'style.dart';

class Sidebar extends StatelessWidget {
  const Sidebar({super.key});

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    int count(ArtifactStatus s) => ws.project.artifacts.where((a) => a.status == s).length;

    return ColoredBox(
      color: scheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            child: Row(
              children: [
                _TabButton(tab: SidebarTab.tree, icon: Icons.account_tree_outlined, label: 'Tree'),
                _TabButton(
                  tab: SidebarTab.questions,
                  icon: statusIcon(ArtifactStatus.question),
                  label: 'Questions',
                  count: count(ArtifactStatus.question),
                ),
                _TabButton(
                  tab: SidebarTab.parked,
                  icon: statusIcon(ArtifactStatus.parked),
                  label: 'Parked',
                  count: count(ArtifactStatus.parked),
                ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: switch (ws.tab) {
              SidebarTab.tree => const ArtifactTree(),
              SidebarTab.questions => const StatusList(status: ArtifactStatus.question),
              SidebarTab.parked => const StatusList(status: ArtifactStatus.parked),
            },
          ),
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({required this.tab, required this.icon, required this.label, this.count});

  final SidebarTab tab;
  final IconData icon;
  final String label;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final selected = ws.tab == tab;
    return Expanded(
      child: Tooltip(
        message: label,
        child: Material(
          color: selected ? scheme.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => ws.tab = tab,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (tab == SidebarTab.tree) ...[
                    Icon(icon, size: 15, color: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant),
                    const SizedBox(width: 5),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                        color: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (count != null && count! > 0) ...[
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: BoxDecoration(
                        color: tab == SidebarTab.questions
                            ? statusColor(ArtifactStatus.question, scheme).withValues(alpha: 0.18)
                            : scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text('$count', style: TextStyle(fontSize: 11, color: scheme.onSurface)),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------------- tree

class _Row {
  const _Row(this.artifact, this.depth, this.hasChildren);
  final Artifact artifact;
  final int depth;
  final bool hasChildren;
}

enum _Drop { before, inside, after }

class ArtifactTree extends StatefulWidget {
  const ArtifactTree({super.key});

  @override
  State<ArtifactTree> createState() => _ArtifactTreeState();
}

class _ArtifactTreeState extends State<ArtifactTree> {
  final _scroll = ScrollController();
  String? _dropTarget;
  _Drop? _dropZone;
  bool _dropOnRoot = false;
  String? _lastRevealed;
  (String, DateTime)? _lastTap;

  static const _rowHeight = 28.0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  List<_Row> _rows(Workspace ws) {
    final rows = <_Row>[];
    void walk(String? parent, int depth) {
      for (final a in ws.project.children(parent)) {
        final hasChildren = ws.project.children(a.id).isNotEmpty;
        rows.add(_Row(a, depth, hasChildren));
        if (hasChildren && ws.expanded.contains(a.id)) walk(a.id, depth + 1);
      }
    }

    walk(null, 0);
    return rows;
  }

  void _scrollToSelected(List<_Row> rows, String? selected) {
    if (selected == null || selected == _lastRevealed) return;
    _lastRevealed = selected;
    final index = rows.indexWhere((r) => r.artifact.id == selected);
    if (index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final top = index * _rowHeight;
      final view = _scroll.position.viewportDimension;
      final offset = _scroll.offset;
      if (top < offset || top + _rowHeight > offset + view) {
        _scroll.animateTo(
          (top - view / 3).clamp(0, _scroll.position.maxScrollExtent),
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final rows = _rows(ws);
    _scrollToSelected(rows, ws.selected);
    final scheme = Theme.of(context).colorScheme;

    return DragTarget<String>(
      onWillAcceptWithDetails: (d) {
        setState(() => _dropOnRoot = true);
        return true;
      },
      onLeave: (_) => setState(() => _dropOnRoot = false),
      onAcceptWithDetails: (d) {
        setState(() => _dropOnRoot = false);
        ws.mutate(label: 'Move', (p) => p.moveArtifact(d.data));
      },
      builder: (context, candidates, _) => Container(
        decoration: BoxDecoration(
          border: _dropOnRoot && _dropTarget == null
              ? Border.all(color: scheme.primary.withValues(alpha: 0.4))
              : null,
        ),
        child: rows.isEmpty
            ? Center(
                child: TextButton.icon(
                  onPressed: () => createArtifactFlow(context),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Create the first note'),
                ),
              )
            : Scrollbar(
                controller: _scroll,
                child: ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.only(top: 4, bottom: 48),
                  itemExtent: _rowHeight,
                  itemCount: rows.length,
                  itemBuilder: (context, i) => _rowWidget(context, ws, rows[i]),
                ),
              ),
      ),
    );
  }

  Widget _rowWidget(BuildContext context, Workspace ws, _Row row) {
    final scheme = Theme.of(context).colorScheme;
    final a = row.artifact;
    final selected = ws.selected == a.id;
    final isTarget = _dropTarget == a.id;
    final indent = 8.0 + row.depth * 14.0;

    final content = Row(
      children: [
        SizedBox(width: indent),
        SizedBox(
          width: 18,
          child: row.hasChildren
              ? InkWell(
                  onTap: () => ws.toggleExpanded(a.id),
                  borderRadius: BorderRadius.circular(4),
                  child: Icon(
                    ws.expanded.contains(a.id) ? Icons.expand_more_rounded : Icons.chevron_right_rounded,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                )
              : null,
        ),
        const SizedBox(width: 2),
        artifactIcon(a, scheme, size: 15),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            a.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: titleStyleFor(
              a,
              TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? scheme.onSecondaryContainer : scheme.onSurface,
              ),
              scheme,
            ),
          ),
        ),
        const SizedBox(width: 6),
      ],
    );

    final tile = Material(
      color: selected
          ? scheme.secondaryContainer
          : isTarget && _dropZone == _Drop.inside
          ? scheme.primaryContainer
          : Colors.transparent,
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        borderRadius: BorderRadius.circular(5),
        // Not onDoubleTap: that delays every single click until the
        // double-tap timeout passes. A second click soon after toggles.
        onTap: () {
          final now = DateTime.now();
          final last = _lastTap;
          _lastTap = (a.id, now);
          if (row.hasChildren && last != null && last.$1 == a.id &&
              now.difference(last.$2) < kDoubleTapTimeout) {
            _lastTap = null;
            ws.toggleExpanded(a.id);
          } else {
            ws.open(a.id);
          }
        },
        onSecondaryTapUp: (d) => _contextMenu(context, ws, a, d.globalPosition),
        child: content,
      ),
    );

    final line = Container(height: 2, color: scheme.primary);
    // The caller's `context` is the list's, whose render object is a sliver:
    // this Builder's context finds the row's own box instead.
    return Builder(builder: (rowContext) => DragTarget<String>(
      onWillAcceptWithDetails: (d) =>
          d.data != a.id && !ws.project.ancestors(a.id).any((x) => x.id == d.data),
      onMove: (d) {
        final box = rowContext.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) return;
        final zone = _zoneFor(box.globalToLocal(d.offset).dy, box.size.height);
        if (_dropTarget != a.id || _dropZone != zone) {
          setState(() {
            _dropTarget = a.id;
            _dropZone = zone;
          });
        }
      },
      onLeave: (_) {
        if (_dropTarget == a.id) setState(() => _dropTarget = null);
      },
      onAcceptWithDetails: (d) {
        final zone = _dropZone ?? _Drop.inside;
        setState(() {
          _dropTarget = null;
          _dropOnRoot = false;
        });
        ws.moveRelative(d.data, a.id, zone.name);
      },
      builder: (context, _, _) => Draggable<String>(
        data: a.id,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(6),
          color: scheme.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                artifactIcon(a, scheme, size: 15),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: Text(a.title, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                ),
              ],
            ),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.4, child: tile),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Stack(
            children: [
              Positioned.fill(child: tile),
              if (isTarget && _dropZone == _Drop.before)
                Positioned(left: indent, right: 0, top: 0, child: line),
              if (isTarget && _dropZone == _Drop.after)
                Positioned(left: indent, right: 0, bottom: 0, child: line),
            ],
          ),
        ),
      ),
    ));
  }

  _Drop _zoneFor(double y, double height) {
    if (y < height * 0.28) return _Drop.before;
    if (y > height * 0.72) return _Drop.after;
    return _Drop.inside;
  }

  Future<void> _contextMenu(BuildContext context, Workspace ws, Artifact a, Offset at) async {
    final scheme = Theme.of(context).colorScheme;
    PopupMenuItem<String> item(String value, IconData icon, String label, {Color? color}) =>
        PopupMenuItem(
          value: value,
          height: 34,
          child: Row(
            children: [
              Icon(icon, size: 17, color: color),
              const SizedBox(width: 10),
              Flexible(child: Text(label, style: TextStyle(color: color), overflow: TextOverflow.ellipsis)),
            ],
          ),
        );

    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        item('note', Icons.note_add_outlined, 'New note inside'),
        item('board', Icons.dashboard_customize_outlined, 'New whiteboard inside'),
        item('kanban', Icons.view_kanban_outlined, 'New Kanban inside'),
        const PopupMenuDivider(),
        item('rename', Icons.edit_outlined, 'Rename…'),
        for (final s in ArtifactStatus.values)
          if (s != a.status)
            item('status:${s.name}', statusIcon(s), 'Mark ${statusLabel(s).toLowerCase()}', color: statusColor(s, scheme)),
        if (a.parent != null) item('top', Icons.vertical_align_top_rounded, 'Move to top level'),
        const PopupMenuDivider(),
        item('delete', Icons.delete_outline_rounded, 'Delete…', color: scheme.error),
      ],
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case 'note':
        await createArtifactFlow(context, parent: a.id);
      case 'board':
        await createArtifactFlow(context, parent: a.id, kind: ArtifactKind.board);
      case 'kanban':
        await createArtifactFlow(context, parent: a.id, kind: ArtifactKind.kanban);
      case 'rename':
        final title = await promptText(context, title: 'Rename', initial: a.title, action: 'Rename');
        if (title != null && title.trim().isNotEmpty) {
          ws.mutate(label: 'Edit', (p) => p.updateArtifact(a.id, title: title));
        }
      case 'top':
        ws.mutate(label: 'Move', (p) => p.moveArtifact(a.id));
      case 'delete':
        final descendants = ws.project.descendants(a.id).length;
        final ok = await confirm(
          context,
          title: 'Delete "${a.title}"?',
          message: descendants == 0
              ? 'It moves to the project trash (.stormcenter/trash) with its relations and comments.'
              : 'It and its $descendants descendant(s) move to the project trash (.stormcenter/trash) with their relations and comments.',
          action: 'Delete',
          destructive: true,
        );
        if (!ok) return;
        final result = ws.mutate(label: 'Delete', (p) => p.deleteArtifact(a.id, recursive: true));
        if (result != null && result.danglingIn.isNotEmpty && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Still linked from ${result.danglingIn.length} artifact(s); those links now show in red.')),
          );
        }
      default:
        if (choice.startsWith('status:')) {
          final status = ArtifactStatus.tryParse(choice.substring(7));
          ws.mutate(label: 'Edit', (p) => p.updateArtifact(a.id, status: status));
        }
    }
  }
}

// ----------------------------------------------------------- status lists

/// Every artifact with [status], grouped under its top-level ancestor.
class StatusList extends StatelessWidget {
  const StatusList({super.key, required this.status});
  final ArtifactStatus status;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final items = ws.project.artifacts.where((a) => a.status == status).toList();
    if (items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Text(
          status == ArtifactStatus.question
              ? 'No open questions. Mark a note as a question from its status chip, or from the tree\'s right-click menu.'
              : 'Nothing parked. Park an idea to come back to it later.',
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
        ),
      );
    }
    final groups = <String, List<Artifact>>{};
    for (final a in items) {
      final root = ws.project.ancestors(a.id).firstOrNull;
      groups.putIfAbsent(root?.title ?? 'Top level', () => []).add(a);
    }
    for (final list in groups.values) {
      list.sort((a, b) => b.updated.compareTo(a.updated));
    }
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 6),
      children: [
        for (final entry in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: Text(
              entry.key,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
            ),
          ),
          for (final a in entry.value)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Material(
                color: ws.selected == a.id ? scheme.secondaryContainer : Colors.transparent,
                borderRadius: BorderRadius.circular(5),
                child: InkWell(
                  borderRadius: BorderRadius.circular(5),
                  onTap: () => ws.open(a.id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: artifactIcon(a, scheme, size: 15),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(a.title, style: const TextStyle(fontSize: 13)),
                              if (a.parent != null)
                                Text(
                                  'in ${ws.project.artifact(a.parent!)?.title ?? '?'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}
