import 'dart:io';
import 'dart:math' as math;

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../state/workspace.dart';
import '../document/markdown_view.dart';
import '../kanban/kanban_screen.dart';
import '../media.dart';
import '../web_page.dart';
import '../fields.dart';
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

/// A colour by name (see [stickyColors]); anything else is no colour.
Color? namedColor(String? name) => stickyColors[name];

/// A fill: a colour name (pastel) or `#rrggbb`; anything else is none.
Color? fillColor(String? value) => stickyColors[value] ?? hexColor(value);

/// An ink (an outline, a text, a line): a colour name (strong, as
/// connectors are drawn) or `#rrggbb`; anything else is none.
Color? inkColor(String? value) => hexColor(boardStrokeColors[value] ?? value);

/// Text that reads on [fill]: dark on a light fill.
Color textOn(Color fill, Color fallback) =>
    fill.a < 0.5 ? fallback : (fill.computeLuminance() > 0.45 ? const Color(0xFF2A2A26) : const Color(0xFFF2F2EE));

/// A font size, in board units, that reads as about 13 px on screen at
/// [zoom] (between 11 and 16 px); in steps of 1.5x, so cards are rebuilt
/// only a few times over a whole zoom.
double readableSize(double zoom) {
  final want = (13 / zoom).clamp(13.0, 160.0);
  final step = (math.log(want / 13) / math.log(1.5)).round();
  return (13 * math.pow(1.5, step)).toDouble();
}

/// A card's accent: the colour set on the card on this board, else the
/// colour of its first tag, else of its status, else none.
Color? cardAccent(Project project, BoardNode node, Artifact a) {
  if (namedColor(node.color) case final c?) return c;
  if (topicOf(project, a) case (_, final c)) return c;
  return hexColor(statusOf(project.schema, a)?.color);
}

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

/// How much of a card to draw, from its size on screen. It only changes
/// when a threshold is crossed, so zooming does not rebuild cards.
enum CardDetail {
  /// Everything: tags and content.
  full,

  /// Too small to read content: a large title only.
  title,

  /// Too small to read anything: a block in the card's colour.
  swatch;

  static CardDetail of(double screenWidth, double screenHeight) {
    // A title needs room for about ten characters a line to read.
    if (screenWidth < 80 || screenHeight < 50) return swatch;
    if (screenWidth < 150 || screenHeight < 70) return title;
    return full;
  }
}

/// Content of a board node at world size (the canvas scales it).
class BoardNodeView extends StatelessWidget {
  const BoardNodeView({
    super.key,
    required this.node,
    required this.detail,
    this.readable = 13,
    this.frameTint,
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
    this.pixels = 0,
  });

  /// Show a drag handle beside each block of a document card.
  final bool blockHandles;

  /// Screen pixels one board unit takes (in steps, see [pixelStep]):
  /// pictures, PDF pages and nested boards in a card are drawn that sharp.
  /// 0: as the device draws.
  final double pixels;

  /// A font size that reads on screen at the current zoom, from
  /// [readableSize].
  final double readable;

  /// A frame's colour (its own, or its cards' topic); null for none.
  final Color? frameTint;

  /// Called when a press lands on a block handle, before the canvas sees it.
  final VoidCallback? onBlockPointerDown;

  final BoardNode node;
  final CardDetail detail;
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
        return _ArtifactCard(node: node, detail: detail, readable: readable, depth: depth, ancestors: ancestors,
            nestedFocused: nestedFocused, onNestedViewChanged: onNestedViewChanged, onExitNested: onExitNested,
            blockHandles: blockHandles, onBlockPointerDown: onBlockPointerDown, pixels: pixels);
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
            style: TextStyle(fontSize: node.fontSize ?? 16, height: 1.35, color: const Color(0xFF2A2A26)),
            onCommit: onCommitText,
            onCancel: onCancelEdit,
          ),
        );
      case BoardNodeType.shape:
        final fill = node.color == BoardNode.noFill
            ? Colors.transparent
            : fillColor(node.color) ?? scheme.surfaceContainerLowest;
        final ink = inkColor(node.stroke);
        final textColor = node.color == BoardNode.noFill || fillColor(node.color) == null
            ? ink ?? scheme.onSurface
            : textOn(fill, scheme.onSurface);
        return CustomPaint(
          painter: ShapePainter(
            shape: node.shape ?? 'rect',
            sides: node.sides,
            dash: node.dash,
            fill: fill,
            stroke: ink ?? scheme.onSurfaceVariant,
            width: node.strokeWidth ?? 1.6,
          ),
          child: Padding(
            // Text stays inside the outline: a polygon's middle (a
            // triangle's lower part).
            padding: node.shape == 'polygon'
                ? _polygonText(node.sides ?? BoardNode.defaultSides, node.w, node.h)
                : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Center(
              child: _NodeText(
                text: node.text ?? '',
                editing: editing,
                center: true,
                style: TextStyle(fontSize: node.fontSize ?? 15, fontWeight: FontWeight.w500, height: 1.3, color: textColor),
                onCommit: onCommitText,
                onCancel: onCancelEdit,
              ),
            ),
          ),
        );
      case BoardNodeType.frame:
        // The title is drawn by the canvas at a size that reads at any
        // zoom (see FrameLabel); here only while it is being edited.
        // A translucent wash of its colour, outlined in it.
        final tint = frameTint;
        return Container(
          decoration: BoxDecoration(
            color: (tint ?? scheme.onSurface).withValues(alpha: tint == null ? 0.05 : 0.14),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: (tint ?? scheme.outline).withValues(alpha: 0.8),
              width: (readable / 7).clamp(2.0, 14.0),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(28, 22, 28, 0),
          alignment: Alignment.topLeft,
          child: editing
              ? _NodeText(
                  text: node.text ?? '',
                  editing: true,
                  maxLines: 1,
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: tint ?? scheme.onSurface),
                  onCommit: onCommitText,
                  onCancel: onCancelEdit,
                )
              : null,
        );
      case BoardNodeType.text:
        final (shown, style) = boardTextLook(node.text ?? '', fontSize: node.fontSize);
        return _NodeText(
          text: editing ? node.text ?? '' : shown,
          editing: editing,
          style: style.copyWith(color: inkColor(node.stroke) ?? scheme.onSurface),
          onCommit: onCommitText,
          onCancel: onCancelEdit,
        );
    }
  }
}

/// How a text node's [text] reads on a board: "# Title" and "## Title" as
/// headings, without the marks. A [fontSize] of its own sets the size of
/// plain text, and headings scale with it.
(String, TextStyle) boardTextLook(String text, {double? fontSize}) {
  final heading = RegExp(r'^(#{1,6})\s+').firstMatch(text);
  final level = heading?[1]!.length ?? 0;
  final scale = (fontSize ?? 18) / 18;
  return (
    heading == null ? text : text.substring(heading.end),
    TextStyle(
      fontSize: scale * switch (level) { 1 => 34, 2 => 28, 3 => 23, _ => 18 },
      fontWeight: level == 0 ? FontWeight.w500 : FontWeight.w700,
      height: 1.3,
    ),
  );
}

/// The height text node [n] needs to show all its text at its width, in
/// [base]'s font: its box then ends where its words do, and so do the
/// connectors that reach it.
double boardTextHeight(BoardNode n, TextStyle base) {
  final (shown, style) = boardTextLook(n.text ?? '', fontSize: n.fontSize);
  final painter = TextPainter(
    text: TextSpan(text: shown.isEmpty ? ' ' : shown, style: base.merge(style)),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: n.w);
  final height = painter.height;
  painter.dispose();
  return height;
}

class _NodeText extends StatefulWidget {
  const _NodeText({
    required this.text,
    required this.editing,
    required this.style,
    required this.onCommit,
    required this.onCancel,
    this.center = false,
    this.maxLines,
  });

  final String text;
  final bool editing;
  final TextStyle style;
  final bool center;
  final int? maxLines;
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
        maxLines: widget.maxLines,
        overflow: widget.maxLines == null ? TextOverflow.fade : TextOverflow.ellipsis,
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
    required this.detail,
    required this.readable,
    required this.depth,
    required this.ancestors,
    required this.nestedFocused,
    required this.onNestedViewChanged,
    required this.onExitNested,
    this.blockHandles = false,
    this.onBlockPointerDown,
    this.pixels = 0,
  });

  final BoardNode node;
  final CardDetail detail;
  final double pixels;
  final double readable;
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

    // Zoomed out to titles, the whole card takes its colour, as a block
    // does further out: a thin stripe is lost at that size.
    final tinted = detail != CardDetail.full && accent != null && !nestedFocused;
    Widget frame(Widget child) => Container(
      decoration: BoxDecoration(
        color: tinted
            ? Color.alphaBlend(accent.withValues(alpha: 0.30), scheme.surfaceContainerLowest)
            : scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border, width: nestedFocused ? 2 : 1),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.07), blurRadius: 8, offset: const Offset(0, 2)),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: accent == null || tinted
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

    // Zoomed far out, a title reads better than unreadable content, and
    // further out a block of colour is all that can be seen. Images and
    // PDFs still show; boards and Kanbans become blocks too, since drawing
    // their contents that small costs the most.
    final textual = a.kind == ArtifactKind.document || a.kind == ArtifactKind.kanban || a.kind == ArtifactKind.board;
    if (textual && detail == CardDetail.swatch && !nestedFocused) {
      // The topic's colour, outlined in the status colour when there is one.
      final status = statusOf(ws.project.schema, a);
      return Container(
        decoration: BoxDecoration(
          color: Color.alphaBlend((accent ?? scheme.outline).withValues(alpha: 0.35), scheme.surfaceContainerLowest),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: status == null ? border : statusColor(status, scheme),
            width: status == null ? 3 : 8,
          ),
        ),
      );
    }
    final compact =
        (a.kind == ArtifactKind.document || a.kind == ArtifactKind.kanban) &&
        detail != CardDetail.full &&
        !nestedFocused;
    final threads = ws.project.threadsFor(a.id).length;
    // Zoomed out, the title grows to stay readable and fills the card.
    // ...but keeps a dozen characters a line, so words do not break.
    final titleSize = compact ? math.min(readable, (node.w - 40) / 6.6).clamp(22.0, 72.0) : 15.0;
    final titleLines = compact ? math.max(1, ((node.h - 24) / (titleSize * 1.25)).floor()) : 2;
    final badges = cardFieldBadges(ws.project.schema, a);
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: compact ? titleSize * 0.15 : 2),
                child: artifactIcon(context, a, size: compact ? titleSize * 0.9 : 16),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  a.title,
                  maxLines: titleLines,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyleFor(context, a,
                    TextStyle(
                      fontSize: titleSize,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                      color: scheme.onSurface,
                    )),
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
          if (!compact && (a.tags.isNotEmpty || a.status != null || badges.isNotEmpty))
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 24),
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (statusOf(ws.project.schema, a) case final status?) StatusBadge(status: status),
                  for (final t in a.tags) TagChip(tag: t, color: tagColor(ws.project, t), dense: true),
                  ...badges,
                ],
              ),
            ),
        ],
      ),
    );
    if (compact) return frame(Align(alignment: Alignment.topLeft, child: header));
    final measuredHeader = _ReportHeight(onHeight: (h) => _headerHeights[node.id] = h, child: header);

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
            ? ScreenImage(file, fit: BoxFit.cover, width: double.infinity)
            : Center(child: Icon(Icons.broken_image_outlined, color: scheme.outline));
      case ArtifactKind.document:
        // Clipped to the card; when the text does not all fit (the card is
        // too short, or the document longer than a card shows) it fades
        // out above a note that it goes on.
        body = Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 12, 10),
          child: _FadeOverflow(
            truncated: a.body.length > cardTextLimit,
            note: 'Continues: double-click to read it all',
            noteColor: scheme.primary,
            child: _ReportHeight(
              onHeight: (h) {
                final head = _headerHeights[node.id];
                // The body's padding and a little air below.
                if (head != null) contentHeights[node.id] = (width: node.w, height: head + h + 22);
              },
              child: _blocks(ws.project, a, scheme),
            ),
          ),
        );
      case ArtifactKind.kanban:
        // Double-clicked, worked in place (as a nested board is), at the
        // scale its preview has: zooming the board is how it gets bigger.
        body = nestedFocused
            ? Padding(
                padding: const EdgeInsets.all(4),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final screen = KanbanScreen(key: ValueKey('kanban-${node.id}'), kanbanId: a.id, inPlace: true);
                    final Kanban kanban;
                    try {
                      kanban = ws.project.readKanban(a.id);
                    } on ProjectException {
                      return screen;
                    }
                    final scale = kanbanFitScale(kanban, constraints.maxWidth);
                    if (scale >= 1) return screen;
                    return ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: constraints.maxWidth / scale,
                        maxWidth: constraints.maxWidth / scale,
                        minHeight: constraints.maxHeight / scale,
                        maxHeight: constraints.maxHeight / scale,
                        child: Transform.scale(scale: scale, alignment: Alignment.topLeft, child: screen),
                      ),
                    );
                  },
                ),
              )
            : Padding(padding: const EdgeInsets.all(4), child: KanbanPreview(kanbanId: a.id, maxCards: 6));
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
                            artifactIcon(context, c, size: 14),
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
      case ArtifactKind.web when a.url != null:
        // Shown; double-clicked, used in place (as a nested board is).
        body = WebPageView(
          key: ValueKey('web-${node.id}'),
          url: a.url!,
          title: a.title,
          interactive: nestedFocused,
          onEscape: nestedFocused ? onExitNested : null,
        );
      case ArtifactKind.pdf when a.file != null:
        body = PdfThumbnail(path: p.join(ws.project.root, a.file!));
      case ArtifactKind.video when a.file != null:
        // Its control bar takes presses; the picture moves the card.
        body = MediaPlayer(
          path: p.join(ws.project.root, a.file!),
          audioOnly: false,
          fill: true,
          wrapBar: (bar) => PressThrough(onDown: onBlockPointerDown, child: bar),
        );
      case ArtifactKind.audio when a.file != null:
        body = Center(
          child: MediaPlayer(
            path: p.join(ws.project.root, a.file!),
            audioOnly: true,
            wrapBar: (bar) => PressThrough(onDown: onBlockPointerDown, child: bar),
          ),
        );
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
          measuredHeader,
          if (a.kind != ArtifactKind.document) const Divider(height: 1),
          Expanded(child: ClipRect(child: pixels > 0 ? AtPixelRatio(pixels: pixels, child: body) : body)),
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
    for (final i in _cardOrder(a, doc)) {
      if (shown >= cardTextLimit) break;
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

  /// The order a card shows [doc]'s blocks in, as indices into it. An
  /// answered question shows its `## Answer` section first: on a board the
  /// card stands for the answer, and the context comes after.
  static List<int> _cardOrder(Artifact a, MarkdownDoc doc) {
    final all = [for (var i = 0; i < doc.blocks.length; i++) i];
    if (!a.isQuestion || a.status != ProjectSchema.answered) return all;
    bool topHeading(int i) =>
        doc.blocks[i].type == BlockType.heading && RegExp(r'^#{1,2} ').hasMatch(doc.blockText(doc.blocks[i]));
    final start = all.where((i) => topHeading(i) && RegExp(r'^## Answer\s*$').hasMatch(doc.blockText(doc.blocks[i]).trim())).firstOrNull;
    if (start == null) return all;
    final end = all.where((i) => i > start && topHeading(i)).firstOrNull ?? all.length;
    return [for (var i = start; i < end; i++) i, for (final i in all) if (i < start || i >= end) i];
  }

  /// First part of a body, with embeds shown as their titles.
  static String _preview(String body) {
    final text = body.length > cardTextLimit ? body.substring(0, cardTextLimit) : body;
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

/// A frame's title, drawn by the canvas over the board at a size that
/// reads at any zoom.
class FrameLabel extends StatelessWidget {
  const FrameLabel({super.key, required this.node, required this.size, this.tint});
  final BoardNode node;
  final double size;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = node.text ?? '';
    return Text(
      title.isEmpty ? 'Frame' : title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: size,
        height: 1.2,
        fontWeight: FontWeight.w700,
        color: (tint == null ? scheme.onSurfaceVariant : Color.lerp(tint, scheme.onSurface, 0.25)!)
            .withValues(alpha: title.isEmpty ? 0.5 : 1),
      ),
    );
  }
}

/// The most of a document a card shows, in characters: past that, double-
/// click to read it.
const cardTextLimit = 6000;

/// The height a document card needs to show all it can, by node id, as
/// last drawn in full at that width (see "Fit to content").
final contentHeights = <String, ({double width, double height})>{};
final _headerHeights = <String, double>{};

/// Room for words in a polygon of [sides] in a [w] by [h] box: a box,
/// wider than tall, inside the circle the polygon's sides touch.
EdgeInsets _polygonText(int sides, double w, double h) {
  final n = sides.clamp(BoardNode.minSides, BoardNode.maxSides);
  final xs = [for (var i = 0; i < n; i++) math.cos(-math.pi / 2 + 2 * math.pi * i / n)];
  final ys = [for (var i = 0; i < n; i++) math.sin(-math.pi / 2 + 2 * math.pi * i / n)];
  final left = xs.reduce(math.min), right = xs.reduce(math.max);
  final top = ys.reduce(math.min), bottom = ys.reduce(math.max);
  // The circle the sides touch, around the polygon's centre.
  final r = math.cos(math.pi / n);
  final (hw, hh) = (r * 0.85, r * 0.55);
  final (sx, sy) = (w / (right - left), h / (bottom - top));
  return EdgeInsets.fromLTRB(
    (-hw - left) * sx,
    (-hh - top) * sy,
    (right - hw) * sx,
    math.max(4, (bottom - hh) * sy),
  );
}

/// Lays its child out at its natural height and clips it to its own;
/// when the child is taller, or [truncated], the child fades out above a
/// one-line [note]. Decided at layout, so it is right on the first frame.
class _FadeOverflow extends SingleChildRenderObjectWidget {
  const _FadeOverflow({required this.truncated, required this.note, required this.noteColor, super.child});
  final bool truncated;
  final String note;
  final Color noteColor;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFadeOverflow(truncated, note, noteColor);

  @override
  void updateRenderObject(BuildContext context, _RenderFadeOverflow r) => r
    ..truncated = truncated
    ..note = note
    ..noteColor = noteColor;
}

class _RenderFadeOverflow extends RenderProxyBox {
  _RenderFadeOverflow(this._truncated, this._note, this._noteColor);

  static const _noteHeight = 22.0;

  bool _truncated;
  set truncated(bool v) {
    if (v == _truncated) return;
    _truncated = v;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  String _note;
  set note(String v) {
    if (v == _note) return;
    _note = v;
    _label = null;
    markNeedsPaint();
  }

  Color _noteColor;
  set noteColor(Color v) {
    if (v == _noteColor) return;
    _noteColor = v;
    _label = null;
    markNeedsPaint();
  }

  TextPainter? _label;
  bool _cut = false;
  final _clip = LayerHandle<ClipRectLayer>();
  final _mask = LayerHandle<ShaderMaskLayer>();

  @override
  void performLayout() {
    final c = child;
    size = constraints.biggest.isFinite ? constraints.biggest : constraints.smallest;
    if (c == null) return;
    c.layout(constraints.copyWith(minHeight: 0, maxHeight: double.infinity), parentUsesSize: true);
    if (!constraints.hasBoundedHeight) size = constraints.constrain(c.size);
    final cut = _truncated || c.size.height > size.height + 1;
    if (cut != _cut) {
      _cut = cut;
      markNeedsCompositingBitsUpdate();
    }
  }

  // The fade is a layer of its own: the clip around it must be one too, or
  // it would not apply to what the fade draws.
  @override
  bool get alwaysNeedsCompositing => child != null && (_cut || _truncated);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      (Offset.zero & size).contains(position) && super.hitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) return;
    final cut = _cut || _truncated;
    final visible = Size(size.width, math.max(0, size.height - (cut ? _noteHeight : 0)));
    _clip.layer = context.pushClipRect(needsCompositing, offset, Offset.zero & visible, (context, offset) {
      if (!cut) {
        context.paintChild(c, offset);
        return;
      }
      final layer = _mask.layer ?? ShaderMaskLayer();
      layer
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.75, 1],
          colors: [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
        ).createShader(Offset.zero & visible)
        ..maskRect = offset & visible
        ..blendMode = BlendMode.dstIn;
      _mask.layer = layer;
      context.pushLayer(layer, (context, offset) => context.paintChild(c, offset), offset);
    }, oldLayer: _clip.layer);
    if (!cut) {
      _mask.layer = null;
      return;
    }
    final label = _label ??= TextPainter(
      text: TextSpan(children: [
        TextSpan(
          text: String.fromCharCode(Icons.more_horiz_rounded.codePoint),
          style: TextStyle(fontFamily: Icons.more_horiz_rounded.fontFamily, fontSize: 15, color: _noteColor),
        ),
        TextSpan(text: '  $_note', style: TextStyle(fontSize: 12, color: _noteColor)),
      ]),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    );
    label.layout(maxWidth: math.max(0, size.width - 28));
    label.paint(context.canvas, offset + Offset(28, size.height - label.height));
  }

  @override
  void dispose() {
    _clip.layer = null;
    _mask.layer = null;
    _label?.dispose();
    super.dispose();
  }
}

/// Reports its child's height after each layout.
class _ReportHeight extends SingleChildRenderObjectWidget {
  const _ReportHeight({required this.onHeight, super.child});
  final void Function(double height) onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderReportHeight(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderReportHeight renderObject) => renderObject.onHeight = onHeight;
}

class _RenderReportHeight extends RenderProxyBox {
  _RenderReportHeight(this.onHeight);
  void Function(double height) onHeight;

  @override
  void performLayout() {
    super.performLayout();
    onHeight(size.height);
  }
}

/// A card's title in full, over the board, for a card too small to read.
class CardTitleTip extends StatelessWidget {
  const CardTitleTip({super.key, required this.artifact});
  final Artifact artifact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: Material(
        elevation: 3,
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              artifactIcon(context, artifact, size: 14),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  artifact.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: scheme.onInverseSurface),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A part of a whiteboard card that takes presses even while the card
/// only hovers (see [HoverOnly]), such as a player's controls: [onDown]
/// tells the board to leave the press alone.
class PressThrough extends StatelessWidget {
  const PressThrough({super.key, required this.onDown, required this.child});
  final VoidCallback? onDown;
  final Widget child;

  @override
  Widget build(BuildContext context) => _PressThroughMarker(
    child: Listener(onPointerDown: (_) => onDown?.call(), child: child),
  );
}

class _PressThroughMarker extends SingleChildRenderObjectWidget {
  const _PressThroughMarker({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPressThrough();
}

class _RenderPressThrough extends RenderProxyBox {}

/// When [enabled], [child] receives hover (tooltips, mouse regions) and
/// nothing else: presses, taps and drags go to what lies around it, as
/// with [IgnorePointer]. Otherwise [child] behaves normally.
class HoverOnly extends SingleChildRenderObjectWidget {
  const HoverOnly({super.key, required this.enabled, super.child});
  final bool enabled;

  @override
  RenderHoverOnly createRenderObject(BuildContext context) => RenderHoverOnly(enabled);

  @override
  void updateRenderObject(BuildContext context, RenderHoverOnly renderObject) => renderObject.enabled = enabled;
}

class RenderHoverOnly extends RenderProxyBox {
  RenderHoverOnly(this.enabled);
  bool enabled;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!enabled) return super.hitTest(result, position: position);
    if (!size.contains(position) || child == null) return false;
    // Only the mouse regions under the pointer that leave the cursor alone
    // (a tooltip's) join the hit: they drive hover, and presses reaching
    // them do nothing. Links and buttons would set their own cursor.
    final inner = BoxHitTestResult();
    child!.hitTest(inner, position: position);
    // A press-through region (a player's controls) is hit as usual.
    if (inner.path.any((e) => e.target is _RenderPressThrough)) return super.hitTest(result, position: position);
    for (final entry in inner.path) {
      if (entry.target case final RenderMouseRegion region when region.cursor == MouseCursor.defer) {
        result.add(HitTestEntry(region));
      }
    }
    return false;
  }
}
