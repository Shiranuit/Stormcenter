import 'dart:io';

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../state/workspace.dart';
import '../document/markdown_view.dart';
import '../kanban/kanban_screen.dart';
import '../media.dart';
import '../style.dart';
import 'board_canvas.dart';
import 'board_painters.dart';

const stickyColors = {
  'yellow': Color(0xFFFFF0A3),
  'orange': Color(0xFFFFDDB5),
  'pink': Color(0xFFFFD2E0),
  'purple': Color(0xFFE3D6FF),
  'blue': Color(0xFFCDE4FF),
  'green': Color(0xFFCFEFC6),
  'gray': Color(0xFFE6E6E1),
};

Color? namedColor(String? name) => stickyColors[name];

/// A card's accent: the colour set on the card on this board, else the
/// colour of its first tag, else none.
Color? cardAccent(Project project, BoardNode node, Artifact a) =>
    namedColor(node.color) ?? (a.tags.isEmpty ? null : tagColor(project, a.tags.first));

/// A block being dragged out of a document card ([nodeId]) on a board.
class BlockDrag {
  const BlockDrag({required this.nodeId, required this.artifactId, required this.blockIndex, required this.body});
  final String nodeId;
  final String artifactId;
  final int blockIndex;

  /// The document's body when the drag started: [blockIndex] only means
  /// something while it is unchanged.
  final String body;
}

/// Content of a board node at world size (the canvas scales it).
class BoardNodeView extends StatelessWidget {
  const BoardNodeView({
    super.key,
    required this.node,
    required this.zoom,
    required this.depth,
    required this.ancestors,
    required this.editing,
    required this.onCommitText,
    required this.onCancelEdit,
    required this.nestedFocused,
    required this.onNestedViewChanged,
    required this.onExitNested,
    this.blockHandles = false,
    this.onBlockPointerDown,
  });

  /// Show a drag handle beside each block of a document card.
  final bool blockHandles;

  /// Called when a press lands on a block handle, before the canvas sees it.
  final VoidCallback? onBlockPointerDown;

  final BoardNode node;
  final double zoom;
  final int depth;
  final Set<String> ancestors;
  final bool editing;
  final void Function(String text) onCommitText;
  final VoidCallback onCancelEdit;
  final bool nestedFocused;
  final void Function(BoardViewport view) onNestedViewChanged;
  final VoidCallback onExitNested;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    switch (node.type) {
      case BoardNodeType.artifact:
        return _ArtifactCard(node: node, zoom: zoom, depth: depth, ancestors: ancestors,
            nestedFocused: nestedFocused, onNestedViewChanged: onNestedViewChanged, onExitNested: onExitNested,
            blockHandles: blockHandles, onBlockPointerDown: onBlockPointerDown);
      case BoardNodeType.sticky:
        final color = namedColor(node.color) ?? stickyColors['yellow']!;
        return Container(
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 6, offset: const Offset(0, 3)),
            ],
          ),
          padding: const EdgeInsets.all(14),
          child: _NodeText(
            text: node.text ?? '',
            editing: editing,
            style: const TextStyle(fontSize: 16, height: 1.35, color: Color(0xFF2A2A26)),
            onCommit: onCommitText,
            onCancel: onCancelEdit,
          ),
        );
      case BoardNodeType.shape:
        final fill = namedColor(node.color) ?? scheme.surfaceContainerLowest;
        final textColor = namedColor(node.color) != null ? const Color(0xFF2A2A26) : scheme.onSurface;
        return CustomPaint(
          painter: ShapePainter(shape: node.shape ?? 'rect', fill: fill, stroke: scheme.onSurfaceVariant),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: node.shape == 'diamond' ? node.w * 0.2 : 14,
              vertical: node.shape == 'diamond' ? node.h * 0.2 : 10,
            ),
            child: Center(
              child: _NodeText(
                text: node.text ?? '',
                editing: editing,
                center: true,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, height: 1.3, color: textColor),
                onCommit: onCommitText,
                onCancel: onCancelEdit,
              ),
            ),
          ),
        );
      case BoardNodeType.text:
        return _NodeText(
          text: node.text ?? '',
          editing: editing,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500, height: 1.3, color: scheme.onSurface),
          onCommit: onCommitText,
          onCancel: onCancelEdit,
        );
    }
  }
}

class _NodeText extends StatefulWidget {
  const _NodeText({
    required this.text,
    required this.editing,
    required this.style,
    required this.onCommit,
    required this.onCancel,
    this.center = false,
  });

  final String text;
  final bool editing;
  final TextStyle style;
  final bool center;
  final void Function(String text) onCommit;
  final VoidCallback onCancel;

  @override
  State<_NodeText> createState() => _NodeTextState();
}

class _NodeTextState extends State<_NodeText> {
  TextEditingController? _controller;
  final _focus = FocusNode();
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && widget.editing) _commit();
    });
    _sync();
  }

  @override
  void didUpdateWidget(_NodeText old) {
    super.didUpdateWidget(old);
    if (widget.editing != old.editing) _sync();
  }

  void _sync() {
    if (widget.editing) {
      _done = false;
      _controller ??= TextEditingController(text: widget.text)
        ..selection = TextSelection(baseOffset: 0, extentOffset: widget.text.length);
      WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
    } else {
      _controller?.dispose();
      _controller = null;
    }
  }

  void _commit() {
    if (_done) return;
    _done = true;
    widget.onCommit(_controller?.text ?? widget.text);
  }

  @override
  void dispose() {
    _controller?.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final align = widget.center ? TextAlign.center : TextAlign.start;
    if (!widget.editing || _controller == null) {
      return Text(
        widget.text.isEmpty ? ' ' : widget.text,
        textAlign: align,
        style: widget.style,
        overflow: TextOverflow.fade,
      );
    }
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          _done = true;
          widget.onCancel();
        },
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _commit,
      },
      child: TextField(
        controller: _controller,
        focusNode: _focus,
        maxLines: null,
        textAlign: align,
        style: widget.style,
        cursorColor: widget.style.color,
        decoration: const InputDecoration.collapsed(hintText: 'Type…'),
      ),
    );
  }
}

class _ArtifactCard extends StatelessWidget {
  const _ArtifactCard({
    required this.node,
    required this.zoom,
    required this.depth,
    required this.ancestors,
    required this.nestedFocused,
    required this.onNestedViewChanged,
    required this.onExitNested,
    this.blockHandles = false,
    this.onBlockPointerDown,
  });

  final BoardNode node;
  final double zoom;
  final int depth;
  final Set<String> ancestors;
  final bool nestedFocused;
  final void Function(BoardViewport view) onNestedViewChanged;
  final VoidCallback onExitNested;
  final bool blockHandles;
  final VoidCallback? onBlockPointerDown;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final a = ws.project.artifact(node.artifact ?? '');
    final accent = a == null ? null : cardAccent(ws.project, node, a);
    final border = nestedFocused ? scheme.primary : (accent?.withValues(alpha: 0.6) ?? scheme.outlineVariant);

    Widget frame(Widget child) => Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border, width: nestedFocused ? 2 : 1),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.07), blurRadius: 8, offset: const Offset(0, 2)),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: accent == null
          ? child
          : Stack(
              children: [
                Positioned.fill(child: child),
                Positioned(left: 0, top: 0, bottom: 0, child: Container(width: 5, color: accent)),
              ],
            ),
    );

    if (a == null) {
      return frame(
        Center(child: Text('Missing artifact', style: TextStyle(color: scheme.error))),
      );
    }

    // Zoomed far out, a title reads better than unreadable content.
    // Only text gets unreadable; images, PDFs and boards still show.
    final compact = (a.kind == ArtifactKind.document || a.kind == ArtifactKind.kanban) && (node.w * zoom < 150 || node.h * zoom < 70);
    final threads = ws.project.threadsFor(a.id).length;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.only(top: 2), child: artifactIcon(a, scheme, size: 16)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  a.title,
                  maxLines: compact ? 4 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyleFor(
                    a,
                    TextStyle(
                      fontSize: compact ? 22 : 15,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                      color: scheme.onSurface,
                    ),
                    scheme,
                  ),
                ),
              ),
              if (threads > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Tooltip(
                    message: '$threads open comment thread${threads == 1 ? '' : 's'}',
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: scheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.mode_comment_outlined, size: compact ? 18 : 12, color: scheme.onTertiaryContainer),
                          const SizedBox(width: 3),
                          Text(
                            '$threads',
                            style: TextStyle(fontSize: compact ? 18 : 11.5, color: scheme.onTertiaryContainer),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (a.tags.isNotEmpty && !compact)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 24),
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final t in a.tags) TagChip(tag: t, color: tagColor(ws.project, t), dense: true),
                ],
              ),
            ),
        ],
      ),
    );
    if (compact) return frame(Align(alignment: Alignment.topLeft, child: header));

    Widget body;
    switch (a.kind) {
      case ArtifactKind.board:
        final cycle = ancestors.contains(a.id);
        body = cycle || depth >= 3
            ? Center(
                child: Text(
                  cycle ? 'Contains itself' : 'Open to see deeper',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              )
            : BoardCanvas(
                key: ValueKey('nested-${node.id}-${a.id}'),
                boardId: a.id,
                depth: depth + 1,
                ancestors: {...ancestors, a.id},
                interactive: nestedFocused,
                initialView: node.view,
                onViewChanged: onNestedViewChanged,
                onExit: onExitNested,
              );
      case ArtifactKind.image:
        final file = a.file == null ? null : File(p.join(ws.project.root, a.file!));
        body = file != null && file.existsSync()
            ? Image.file(file, fit: BoxFit.cover, width: double.infinity)
            : Center(child: Icon(Icons.broken_image_outlined, color: scheme.outline));
      case ArtifactKind.document:
        body = Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 12, 10),
          child: ShaderMask(
            shaderCallback: (r) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0.8, 1],
              colors: [Colors.white, Colors.transparent],
            ).createShader(r),
            blendMode: BlendMode.dstIn,
            child: OverflowBox(
              alignment: Alignment.topLeft,
              maxHeight: double.infinity,
              child: _blocks(ws.project, a, scheme),
            ),
          ),
        );
      case ArtifactKind.kanban:
        body = Padding(padding: const EdgeInsets.all(4), child: KanbanPreview(kanbanId: a.id, maxCards: 6));
      case ArtifactKind.folder:
        final inside = ws.project.children(a.id);
        body = Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: inside.isEmpty
              ? Text('Empty folder', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final c in inside.take(8))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            artifactIcon(c, scheme, size: 14),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                            ),
                          ],
                        ),
                      ),
                    if (inside.length > 8)
                      Text('and ${inside.length - 8} more', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  ],
                ),
        );
      case ArtifactKind.pdf when a.file != null:
        body = PdfThumbnail(path: p.join(ws.project.root, a.file!));
      case ArtifactKind.video when a.file != null:
        body = MediaPlayer(path: p.join(ws.project.root, a.file!), audioOnly: false, controls: false);
      default:
        body = Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(kindIcon(a.kind), size: 36, color: scheme.onSurfaceVariant),
              const SizedBox(height: 6),
              Text(p.basename(a.file ?? ''), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            ],
          ),
        );
    }

    return frame(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          if (a.kind != ArtifactKind.document) const Divider(height: 1),
          Expanded(child: ClipRect(child: body)),
        ],
      ),
    );
  }

  /// The body block by block (as far as a card can show), each with a drag
  /// handle in the left gutter when [blockHandles] is on.
  Widget _blocks(Project project, Artifact a, ColorScheme scheme) {
    final doc = MarkdownDoc(a.body);
    final rows = <Widget>[];
    var shown = 0;
    for (var i = 0; i < doc.blocks.length && shown < 1600; i++) {
      final b = doc.blocks[i];
      final text = doc.blockText(b);
      shown += text.length;
      final draggable = blockHandles && b.type != BlockType.embed && b.type != BlockType.rule;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 22,
              child: draggable
                  ? Listener(
                      onPointerDown: (_) => onBlockPointerDown?.call(),
                      child: Draggable<BlockDrag>(
                        data: BlockDrag(nodeId: node.id, artifactId: a.id, blockIndex: i, body: a.body),
                        dragAnchorStrategy: pointerDragAnchorStrategy,
                        feedback: _BlockFeedback(text: withoutAnchors(text)),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.grab,
                          child: Tooltip(
                            message: b.type == BlockType.heading
                                ? 'Drag this section out onto the board'
                                : 'Drag this block out onto the board',
                            child: Padding(
                              padding: const EdgeInsets.only(right: 2),
                              child: Icon(Icons.drag_indicator_rounded, size: 20, color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ),
                      ),
                    )
                  : null,
            ),
            Expanded(
              child: IgnorePointer(
                child: MarkdownView(
                  source: _preview(text),
                  titleOf: (id) => project.artifact(id)?.title,
                  onWikiLink: (id, anchor) {},
                ),
              ),
            ),
          ],
          ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }

  /// First part of a body, with embeds shown as their titles.
  static String _preview(String body) {
    final text = body.length > 1600 ? body.substring(0, 1600) : body;
    return text.replaceAllMapped(
      RegExp(r'^\s*!\[\[([a-z0-9]+)(?:\|([^\]]*))?\]\]\s*$', multiLine: true),
      (m) => '- [[${m[1]}${m[2] == null ? '' : '|${m[2]}'}]]',
    );
  }
}

class _BlockFeedback extends StatelessWidget {
  const _BlockFeedback({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 6,
      color: scheme.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 240,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.primary),
        ),
        child: Text(
          text.trim(),
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, color: scheme.onSurface),
        ),
      ),
    );
  }
}
