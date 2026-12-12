import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:path/path.dart' as p;
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

import '../state/workspace.dart';
import 'dialogs.dart';
import 'fields.dart';
import 'media.dart' show withMediaClosed;
import 'style.dart';
import 'templates.dart';
import 'toast.dart';
import 'clipped_text.dart';

class Sidebar extends StatelessWidget {
  const Sidebar({super.key});

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    int count(String which) => ws.project.artifacts.where((a) => IdeaList.shows(which, a)).length;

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
                  icon: questionIcon,
                  label: 'Questions',
                  count: count(ProjectSchema.question),
                ),
                _TabButton(
                  tab: SidebarTab.parked,
                  icon: parkedIcon,
                  label: 'Parked',
                  count: count(ProjectSchema.parked),
                ),
                const _TabButton(tab: SidebarTab.tags, icon: Icons.sell_outlined, label: 'Tags'),
                const _TabButton(tab: SidebarTab.templates, icon: Icons.category_outlined, label: 'Templates'),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: switch (ws.tab) {
              SidebarTab.tree => const ArtifactTree(),
              SidebarTab.questions => const IdeaList(which: ProjectSchema.question),
              SidebarTab.parked => const IdeaList(which: ProjectSchema.parked),
              SidebarTab.tags => const TagList(),
              SidebarTab.templates => const TemplateTree(),
            },
          ),
        ],
      ),
    );
  }
}

/// A sidebar tab. The open one shows its name; the others are icons, with
/// their count as a badge and their name on hover.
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
    final shown = count != null && count! > 0;
    final foreground = selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant;
    final questions = tab == SidebarTab.questions;
    final icon = Badge(
      isLabelVisible: shown,
      label: Text('$count'),
      backgroundColor: questions ? questionColor : scheme.onSurfaceVariant,
      textColor: questions ? Colors.black : scheme.surface,
      textStyle: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      offset: const Offset(9, -6),
      child: Icon(this.icon, size: 17, color: foreground),
    );
    final button = Tooltip(
      message: label,
      child: Material(
        color: selected ? scheme.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => ws.tab = tab,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 9),
            child: selected
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      icon,
                      SizedBox(width: shown ? 12 : 6),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: foreground),
                        ),
                      ),
                    ],
                  )
                : icon,
          ),
        ),
      ),
    );
    return selected ? Expanded(child: button) : Padding(padding: const EdgeInsets.symmetric(horizontal: 1), child: button);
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
    final project = ws.project;
    // Questions about something show on it and in the Questions tab, not
    // here: the tree is for folders and what was written on its own.
    final aboutSomething = {
      for (final r in project.relations)
        if (r.type == Project.questionsRelation && project.artifact(r.to.artifact) != null) r.from.artifact,
    };
    bool shown(Artifact a) =>
        !(aboutSomething.contains(a.id) && a.isQuestion);
    final rows = <_Row>[];
    void walk(String? parent, int depth) {
      for (final a in project.children(parent).where(shown)) {
        final hasChildren = project.children(a.id).any(shown);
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
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (kind, label) in const [
                      (ArtifactKind.folder, 'Create a folder'),
                      (ArtifactKind.document, 'Create a document'),
                      (ArtifactKind.board, 'Create a whiteboard'),
                      (ArtifactKind.kanban, 'Create a Kanban'),
                      (ArtifactKind.web, 'Create a web page'),
                    ])
                      TextButton.icon(
                        onPressed: () => createFlow(context, kind: kind, topLevel: true),
                        icon: Icon(kindIcon(kind)),
                        label: Text(label),
                      ),
                  ],
                ),
              )
            // Right-clicking the empty space below the rows creates at the
            // top level (rows handle their own right-clicks first).
            : GestureDetector(
                behavior: HitTestBehavior.translucent,
                onSecondaryTapUp: (d) => _topLevelMenu(context, d.globalPosition),
                child: Scrollbar(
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
      ),
    );
  }

  /// New things at the top level of the tree, outside any folder.
  Future<void> _topLevelMenu(BuildContext context, Offset at) async {
    final choice = await showMenu<ArtifactKind>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        for (final (kind, label) in const [
          (ArtifactKind.folder, 'New folder'),
          (ArtifactKind.document, 'New document'),
          (ArtifactKind.board, 'New whiteboard'),
          (ArtifactKind.kanban, 'New Kanban'),
          (ArtifactKind.web, 'New web page'),
        ])
          PopupMenuItem(
            value: kind,
            height: 34,
            child: Row(
              children: [
                Icon(kindIcon(kind), size: 17),
                const SizedBox(width: 10),
                Text(label),
              ],
            ),
          ),
      ],
    );
    if (choice != null && context.mounted) await createFlow(context, kind: choice, topLevel: true);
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
        artifactIcon(context, a, size: 15),
        const SizedBox(width: 7),
        Expanded(
          child: ClippedText(
            a.title,
            style: titleStyleFor(context, a,
              TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? scheme.onSecondaryContainer : scheme.onSurface,
              )),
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
        final zone = _zoneFor(box.globalToLocal(d.offset).dy, box.size.height, folder: a.kind == ArtifactKind.folder);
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
                artifactIcon(context, a, size: 15),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: ClippedText(a.title, style: const TextStyle(fontSize: 13)),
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

  /// Only folders take things inside: on other rows a drop goes above or
  /// below.
  _Drop _zoneFor(double y, double height, {required bool folder}) {
    if (!folder) return y < height / 2 ? _Drop.before : _Drop.after;
    if (y < height * 0.28) return _Drop.before;
    if (y > height * 0.72) return _Drop.after;
    return _Drop.inside;
  }

  Future<void> _contextMenu(BuildContext context, Workspace ws, Artifact a, Offset at) async {
    final scheme = Theme.of(context).colorScheme;
    final folder = a.kind == ArtifactKind.folder;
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
        if (folder) ...[
          item('new:folder', Icons.create_new_folder_outlined, 'New folder inside'),
          item('new:document', Icons.note_add_outlined, 'New document inside'),
          item('new:board', Icons.dashboard_customize_outlined, 'New whiteboard inside'),
          item('new:kanban', Icons.view_kanban_outlined, 'New Kanban inside'),
          item('new:web', Icons.public_rounded, 'New web page inside'),
        ],
        item(
          'question',
          Icons.help_outline_rounded,
          folder ? 'New question in this folder' : 'New question about this',
          color: questionColor,
        ),
        const PopupMenuDivider(),
        item('rename', Icons.edit_outlined, 'Rename…'),
        item('tag', Icons.sell_outlined, 'Add tag…'),
        for (final m in statusMoves(ws.project.schema, a))
          item(m.value, statusMoveIcon(m), m.label, color: statusMoveColor(m, scheme)),
        item('move', Icons.drive_file_move_outlined, 'Move to…'),
        const PopupMenuDivider(),
        item('delete', Icons.delete_outline_rounded, 'Delete…', color: scheme.error),
      ],
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case 'question':
        await createFlow(
          context,
          idea: ProjectSchema.question,
          parent: folder ? a.id : defaultPlace(ws.project, a),
          about: folder ? null : a.id,
        );
      case 'tag':
        final tag = await pickTag(context, exclude: a.tags.toSet());
        if (tag != null) ws.mutate(label: 'Tag', (p) => p.updateArtifact(a.id, tags: [...a.tags, tag]));
      case 'move':
        await moveToFolderFlow(context, a);
      case 'rename':
        final title = await promptText(context, title: 'Rename', initial: a.title, action: 'Rename');
        if (title != null && title.trim().isNotEmpty) {
          ws.mutate(label: 'Edit', (p) => p.updateArtifact(a.id, title: title));
        }
      case 'delete':
        final descendants = ws.project.descendants(a.id).length;
        final ok = await confirm(
          context,
          title: 'Delete "${a.title}"?',
          message: descendants == 0
              ? 'It moves to the trash (project menu › Trash) with its relations and comments, and can be restored from there.'
              : 'It and its $descendants descendant(s) move to the trash (project menu › Trash) with their relations and comments, and can be restored from there.',
          action: 'Delete',
          destructive: true,
        );
        if (!ok) return;
        // Players and PDF views showing its files let go of them first.
        final files = [
          for (final x in [a, ...ws.project.descendants(a.id)])
            if (x.file != null) p.join(ws.project.root, x.file!),
        ];
        final result = await withMediaClosed(
          files,
          () => ws.mutate(label: 'Delete', (project) => project.deleteArtifact(a.id, recursive: true)),
        );
        if (result != null && result.danglingIn.isNotEmpty && context.mounted) {
          showToast(context, 'Still linked from ${result.danglingIn.length} artifact(s); those links now show in red.');
        }
      default:
        if (choice.startsWith('new:')) {
          await createFlow(context, kind: ArtifactKind.parse(choice.substring(4)), parent: a.id);
        } else {
          applyStatusMove(ws, a.id, choice);
        }
    }
  }
}

// ------------------------------------------------------ questions, parked

/// The open questions ([which] is [ProjectSchema.question]) or the parked
/// ideas ([ProjectSchema.parked]), grouped by their top-level folder, with
/// what each is about.
class IdeaList extends StatelessWidget {
  const IdeaList({super.key, required this.which});
  final String which;

  static bool shows(String which, Artifact a) =>
      which == ProjectSchema.question ? a.isOpenQuestion : a.isA(ProjectSchema.idea) && a.status == which;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final items = ws.project.artifacts.where((a) => shows(which, a)).toList();
    final question = which == ProjectSchema.question;
    // Questions and parked ideas created from a document point at it.
    List<Artifact> about(Artifact a) => [
      for (final r in ws.project.relationsOf(a.id))
        if (r.from.artifact == a.id && r.to.artifact != a.id)
          ?ws.project.artifact(r.to.artifact),
    ];
    final add = Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => createFlow(
            context,
            idea: which,
            about: ws.current?.kind == ArtifactKind.folder ? null : ws.current?.id,
          ),
          icon: const Icon(Icons.add_rounded, size: 18),
          label: Text(question ? 'New question' : 'Park an idea'),
        ),
      ),
    );
    if (items.isEmpty) {
      return ListView(
        children: [
          add,
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Text(
              question
                  ? 'No open questions. Ask one here, or from a document\'s header: it gets linked to that document.'
                  : 'Nothing parked. Park an idea to come back to it later.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
          ),
        ],
      );
    }
    final groups = <String, List<Artifact>>{};
    for (final a in items) {
      final root = ws.project.ancestors(a.id).firstOrNull;
      groups.putIfAbsent(root?.title ?? 'Top level', () => []).add(a);
    }
    // Questions with no answer at all come before those with a leaning.
    int leaning(Artifact a) => question && a.status == ProjectSchema.leaning ? 1 : 0;
    for (final list in groups.values) {
      list.sort((a, b) {
        final c = leaning(a).compareTo(leaning(b));
        return c != 0 ? c : b.updated.compareTo(a.updated);
      });
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 6),
      children: [
        add,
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
                          child: artifactIcon(context, a, size: 15),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(a.title, style: const TextStyle(fontSize: 13)),
                              if (leaning(a) == 1)
                                Text(
                                  'Leaning: has a tentative answer',
                                  style: const TextStyle(fontSize: 11.5, color: leaningColor),
                                ),
                              for (final d in about(a).take(3))
                                Text(
                                  '↳ ${d.title}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11.5, color: scheme.primary),
                                ),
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

// -------------------------------------------------------------------- tags

/// Every tag with its count and colour; picking one lists what carries it.
/// The Tags tab: every tag in use with its count and colour, listed under
/// the groups the project arranges them in (headings only), then the
/// others. Drag a tag onto a group to move it there; pick one to see what
/// carries it.
class TagList extends StatefulWidget {
  const TagList({super.key});

  @override
  State<TagList> createState() => _TagListState();
}

class _TagListState extends State<TagList> {
  /// Groups folded to their heading.
  final _folded = <String>{};

  /// Whether a tag is being dragged: the drop zones show.
  bool _dragging = false;

  void _drop(Workspace ws, String tag, String? group) {
    if (ws.project.tagGroupOf(tag)?.name == group) return;
    ws.mutate(
      label: group == null ? 'Ungroup tag' : 'Group tag',
      (p) => group == null ? p.ungroupTags([tag]) : p.groupTags(group, [tag]),
    );
  }

  Future<String?> _askGroupName(BuildContext context, {String? initial}) => promptText(
    context,
    title: initial == null ? 'New tag group' : 'Rename the group',
    initial: initial ?? '',
    hint: 'A heading tags are listed under: a theme, an area…',
    action: initial == null ? 'Create' : 'Rename',
  );

  Future<void> _moveToGroup(BuildContext context, Workspace ws, String tag, Offset at) async {
    final current = ws.project.tagGroupOf(tag)?.name;
    final choice = await menuAt(context, at, [
      for (final g in ws.project.tagGroups)
        optionItem('g:${g.name}', g.name, icon: g.name == current ? Icons.check_rounded : Icons.folder_outlined),
      if (ws.project.tagGroups.isNotEmpty) const PopupMenuDivider(),
      optionItem('new', 'New group…', icon: Icons.create_new_folder_outlined),
      if (current != null) optionItem('none', 'No group', icon: Icons.block_rounded),
    ]);
    if (choice == null || !context.mounted) return;
    if (choice == 'none') return _drop(ws, tag, null);
    final group = choice == 'new' ? await _askGroupName(context) : choice.substring(2);
    if (group == null || group.trim().isEmpty) return;
    _drop(ws, tag, group.trim());
  }

  Future<void> _groupMenu(BuildContext context, Workspace ws, TagGroup g, Offset at) async {
    final groups = ws.project.tagGroups;
    final i = groups.indexWhere((x) => x.name == g.name);
    final hue = hexColor(g.color);
    final choice = await menuAt(context, at, [
      // Its colour: what its tags without one of their own take.
      PopupMenuItem(
        enabled: false,
        height: 40,
        child: SizedBox(
          width: 6 * 28,
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final c in tagPalette)
                Builder(
                  builder: (menuContext) => InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => Navigator.pop(menuContext, 'color:${colorHex(c)}'),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: hue == c ? Border.all(color: Theme.of(context).colorScheme.onSurface, width: 2) : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      if (g.color != null)
        optionItem('nocolor', 'No colour', description: 'Its tags keep their own', icon: Icons.format_color_reset_outlined),
      const PopupMenuDivider(),
      optionItem('rename', 'Rename…', icon: Icons.edit_outlined),
      if (i > 0) optionItem('up', 'Move up', icon: Icons.arrow_upward_rounded),
      if (i < groups.length - 1) optionItem('down', 'Move down', icon: Icons.arrow_downward_rounded),
      const PopupMenuDivider(),
      optionItem('remove', 'Remove the group', description: 'Its tags stay, in no group', icon: Icons.delete_outline_rounded),
    ]);
    if (choice == null || !context.mounted) return;
    if (choice.startsWith('color:') || choice == 'nocolor') {
      final color = choice == 'nocolor' ? '' : choice.substring(6);
      ws.mutate(label: 'Tag group colour', (p) => p.updateTagGroup(g.name, color: color));
      return;
    }
    switch (choice) {
      case 'rename':
        final to = await _askGroupName(context, initial: g.name);
        if (to == null || to.trim().isEmpty || to.trim() == g.name) return;
        ws.mutate(label: 'Rename tag group', (p) => p.updateTagGroup(g.name, to: to));
      case 'up' || 'down':
        ws.mutate(label: 'Move tag group', (p) => p.updateTagGroup(g.name, index: i + (choice == 'up' ? -1 : 1)));
      case 'remove':
        ws.mutate(label: 'Remove tag group', (p) => p.removeTagGroup(g.name));
    }
  }

  Widget _chip(Workspace ws, String tag, int count, String? selected) {
    final chip = TagChip(tag: tag, count: count, color: tagColor(ws.project, tag), onTap: () => ws.showTag(tag));
    return Draggable<String>(
      data: tag,
      onDragStarted: () => setState(() => _dragging = true),
      onDragEnd: (_) => setState(() => _dragging = false),
      feedback: Material(type: MaterialType.transparency, child: chip),
      childWhenDragging: Opacity(opacity: 0.3, child: chip),
      child: Builder(
        builder: (chipContext) => GestureDetector(
          onSecondaryTapUp: (d) => _tagMenu(chipContext, ws, tag, d.globalPosition),
          child: Opacity(opacity: selected == null || selected == tag ? 1 : 0.55, child: chip),
        ),
      ),
    );
  }

  /// A group's section (or, with [group] null, the tags in none): its
  /// heading and its tags, a drop target for tags dragged from elsewhere.
  Widget _section(Workspace ws, Map<String, int> counts, String? selected, TagGroup? group, List<String> tags) {
    final scheme = Theme.of(context).colorScheme;
    final folded = group != null && _folded.contains(group.name);
    return DragTarget<String>(
      onWillAcceptWithDetails: (d) => ws.project.tagGroupOf(d.data)?.name != group?.name,
      onAcceptWithDetails: (d) => _drop(ws, d.data, group?.name),
      builder: (context, candidates, _) {
        final hovered = candidates.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
          decoration: BoxDecoration(
            color: hovered ? scheme.primary.withValues(alpha: 0.10) : null,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: hovered ? scheme.primary : (_dragging ? scheme.outlineVariant : Colors.transparent)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Builder(
                builder: (header) => InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: group == null ? null : () => setState(() => folded ? _folded.remove(group.name) : _folded.add(group.name)),
                  onSecondaryTapUp: group == null ? null : (d) => _groupMenu(header, ws, group, d.globalPosition),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(
                          group == null
                              ? Icons.sell_outlined
                              : (folded ? Icons.chevron_right_rounded : Icons.expand_more_rounded),
                          size: 17,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        if (hexColor(group?.color) case final hue?) ...[
                          Container(width: 9, height: 9, decoration: BoxDecoration(color: hue, shape: BoxShape.circle)),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(
                            group?.name ?? 'Other tags',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text('${tags.length}', style: TextStyle(fontSize: 11.5, color: scheme.outline)),
                        const Spacer(),
                        if (group != null)
                          Builder(
                            builder: (button) => IconButton(
                              tooltip: 'Colour, rename, move or remove the group',
                              visualDensity: VisualDensity.compact,
                              iconSize: 16,
                              icon: const Icon(Icons.more_horiz_rounded),
                              onPressed: () {
                                final box = button.findRenderObject()! as RenderBox;
                                _groupMenu(button, ws, group, box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (!folded)
                tags.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
                        child: Text(
                          group == null ? 'Drop a tag here to take it out of its group.' : 'Drag tags here.',
                          style: TextStyle(fontSize: 12, color: scheme.outline),
                        ),
                      )
                    : Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [for (final t in tags) _chip(ws, t, counts[t]!, selected)],
                      ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final counts = ws.project.tagCounts();
    if (counts.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Text(
          'No tags yet. Add one from a document\'s header or the tree\'s right-click menu.',
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
        ),
      );
    }
    final selected = counts.containsKey(ws.selectedTag) ? ws.selectedTag : null;
    final tagged = selected == null
        ? const <Artifact>[]
        : (ws.project.artifacts.where((a) => a.tags.contains(selected)).toList()
            ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase())));
    final groups = ws.project.tagGroups;
    final rest = [for (final t in counts.keys) if (ws.project.tagGroupOf(t) == null) t];

    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(
                  'TAGS',
                  style: TextStyle(fontSize: 11.5, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () async {
                final name = await _askGroupName(context);
                if (name == null || name.trim().isEmpty) return;
                ws.mutate(label: 'New tag group', (p) => p.groupTags(name, const []));
              },
              icon: const Icon(Icons.create_new_folder_outlined, size: 17),
              label: const Text('New group'),
            ),
          ],
        ),
        if (groups.isEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final e in counts.entries) _chip(ws, e.key, e.value, selected)],
          )
        else ...[
          for (final g in groups) _section(ws, counts, selected, g, [for (final t in g.tags) if (counts.containsKey(t)) t]),
          _section(ws, counts, selected, null, rest),
        ],
        if (selected != null) ...[
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text(
                  '#$selected',
                  style: TextStyle(fontWeight: FontWeight.w600, color: tagColor(ws.project, selected)),
                ),
              ),
              IconButton(
                tooltip: 'Colour, description, rename, group…',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.more_horiz_rounded, size: 18),
                onPressed: () {
                  final box = context.findRenderObject() as RenderBox;
                  _tagMenu(context, ws, selected, box.localToGlobal(Offset(box.size.width - 40, 60)));
                },
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              ws.project.tagDescription(selected) ?? 'No description: right-click the tag to write what it means.',
              style: TextStyle(
                fontSize: 12.5,
                color: scheme.onSurfaceVariant,
                fontStyle: ws.project.tagDescription(selected) == null ? FontStyle.italic : null,
              ),
            ),
          ),
          for (final a in tagged)
            Material(
              color: ws.selected == a.id ? scheme.secondaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
              child: InkWell(
                borderRadius: BorderRadius.circular(5),
                onTap: () => ws.open(a.id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: Row(
                    children: [
                      artifactIcon(context, a, size: 15),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ClippedText(a.title, style: const TextStyle(fontSize: 13)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ] else
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Text(
              groups.isEmpty
                  ? 'Pick a tag to see what carries it. Hover one to read what it means; right-click it to describe it, change its colour, rename it or put it in a group. New group arranges tags under headings (by theme, area…). In search (Ctrl+K), type #tag to filter.'
                  : 'Pick a tag to see what carries it. Drag a tag onto a group to move it there; right-click it to describe it, change its colour or rename it. Click a group to fold it. In search (Ctrl+K), type #tag to filter.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
            ),
          ),
      ],
    );
  }

  Future<void> _tagMenu(BuildContext context, Workspace ws, String tag, Offset at) async {
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        PopupMenuItem(
          enabled: false,
          height: 40,
          child: SizedBox(
            width: 6 * 28,
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final c in tagPalette)
                  Builder(builder: (menuContext) => InkWell(
                    customBorder: const CircleBorder(),
                    // The item is disabled so the row itself doesn't pick
                    // anything; the swatches close the menu themselves.
                    onTap: () => Navigator.pop(menuContext, 'color:${colorHex(c)}'),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: tagColor(ws.project, tag) == c
                            ? Border.all(color: Theme.of(context).colorScheme.onSurface, width: 2)
                            : null,
                      ),
                    ),
                  )),
              ],
            ),
          ),
        ),
        if (ws.project.tagColors.containsKey(tag))
          const PopupMenuItem(value: 'reset', height: 34, child: Text('Default colour')),
        const PopupMenuItem(value: 'describe', height: 34, child: Text('Description…')),
        const PopupMenuItem(value: 'rename', height: 34, child: Text('Rename or merge…')),
        const PopupMenuItem(value: 'group', height: 34, child: Text('Move to group…')),
      ],
    );
    if (choice == null || !context.mounted) return;
    if (choice.startsWith('color:')) {
      ws.mutate(label: 'Tag colour', (p) => p.setTagColor(tag, choice.substring(6)));
    } else if (choice == 'reset') {
      ws.mutate(label: 'Tag colour', (p) => p.setTagColor(tag, null));
    } else if (choice == 'describe') {
      final text = await promptText(
        context,
        title: 'What #$tag means',
        initial: ws.project.tagDescriptions[tag] ?? ws.project.tagDescription(tag),
        hint: 'Shown when hovering the tag. Empty: no description',
        action: 'Save',
      );
      if (text == null) return;
      ws.mutate(label: 'Tag description', (p) => p.setTagDescription(tag, text));
    } else if (choice == 'group') {
      await _moveToGroup(context, ws, tag, at);
    } else if (choice == 'rename') {
      final to = await promptText(
        context,
        title: 'Rename #$tag',
        initial: tag,
        hint: 'An existing tag merges them',
        action: 'Rename',
      );
      if (to == null) return;
      final renamed = ws.mutate(label: 'Rename tag', (p) {
        p.renameTag(tag, to);
        return Project.normalizeTag(to);
      });
      if (renamed != null) ws.showTag(renamed);
    }
  }
}
