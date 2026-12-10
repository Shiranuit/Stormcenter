import 'dart:async';
import 'dart:io';

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/rendering.dart' show SelectionStatus;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:re_editor/re_editor.dart';

import '../board/board_screen.dart';
import '../editor/markdown_editor.dart';
import '../kanban/kanban_screen.dart';
import '../media.dart';
import '../../state/workspace.dart';
import '../dialogs.dart';
import '../style.dart';
import 'markdown_view.dart';

final _anchorOnly = RegExp(r'^\s*\^([A-Za-z0-9-]+)\s*$');
final _trailingAnchor = RegExp(r'[ \t]+\^[A-Za-z0-9-]+[ \t]*$');

/// An in-progress edit of one block (or of a new block when [blockIndex]
/// is null, inserted after [insertAfter]).
class _Edit {
  _Edit({
    required this.blockIndex,
    required this.insertAfter,
    required this.bodyAtStart,
    required this.original,
    required this.anchor,
    required this.anchorOnOwnLine,
    required String text,
  }) : controller = CodeLineEditingController.fromText(text);

  final int? blockIndex;
  final int insertAfter;
  final String bodyAtStart;
  final String original;
  final String? anchor;
  final bool anchorOnOwnLine;
  final CodeLineEditingController controller;
  final focus = FocusNode();

  void dispose() {
    controller.dispose();
    focus.dispose();
  }
}

/// The editable body of the open artifact: rendered markdown blocks that
/// turn into a source editor when clicked, with embeds shown inline.
class DocumentBody extends StatefulWidget {
  const DocumentBody({super.key, required this.artifact, this.header});

  final Artifact artifact;
  final Widget? header;

  @override
  State<DocumentBody> createState() => _DocumentBodyState();
}

class _DocumentBodyState extends State<DocumentBody> {
  final _scroll = ScrollController();
  final _blockKeys = <String, GlobalKey>{};
  _Edit? _edit;
  String? _highlight;
  Timer? _highlightTimer;
  int _handledFocus = -1;

  /// Blocks holding part of the text selection, and the selected text.
  /// A comment on the selection goes on the first of them.
  final _selectedBlocks = <int>{};
  int? _selectionBlock;
  String _selectedText = '';

  /// The selection as it was when the comment button was pressed, in case
  /// the press itself changes the selection before the tap completes.
  (int, String)? _armedSelection;

  Artifact get artifact => widget.artifact;

  @override
  void didUpdateWidget(DocumentBody old) {
    super.didUpdateWidget(old);
    if (old.artifact.id != widget.artifact.id) {
      _cancelEdit();
      _blockKeys.clear();
      _selectedBlocks.clear();
      _selectionBlock = null;
      _selectedText = '';
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  // -------------------------------------------------------------- selection

  void _onBlockSelection(int index, bool selected) {
    selected ? _selectedBlocks.add(index) : _selectedBlocks.remove(index);
    final first = _selectedBlocks.isEmpty ? null : _selectedBlocks.reduce((a, b) => a < b ? a : b);
    if (first == _selectionBlock) return;
    // Selection updates can arrive during layout: rebuild after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _selectionBlock = first);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Opens a new comment thread on the selected text, in its first block.
  void _commentOnSelection() {
    final armed = _armedSelection;
    _armedSelection = null;
    final index = armed?.$1 ?? _selectionBlock;
    final text = (armed?.$2 ?? _selectedText).trim();
    if (index == null) return;
    final doc = MarkdownDoc(WorkspaceScope.read(context).project.artifact(artifact.id)?.body ?? '');
    if (index >= doc.blocks.length || !_commentable(doc.blocks[index])) return;
    final ws = WorkspaceScope.read(context);
    final anchor = ws.mutate(label: 'Anchor block', (p) => p.anchorBlock(artifact.id, blockIndex: index));
    if (anchor != null) ws.showComments(anchor: anchor, quote: text.isEmpty ? null : text);
  }

  @override
  void dispose() {
    _edit?.dispose();
    _highlightTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- editing

  void _startEdit(int index) {
    final ws = WorkspaceScope.read(context);
    final previous = _edit;
    if (previous != null) {
      // Committing may add or remove blocks above the one clicked.
      final before = MarkdownDoc(ws.project.artifact(artifact.id)?.body ?? '').blocks.length;
      _commit();
      final after = MarkdownDoc(ws.project.artifact(artifact.id)?.body ?? '').blocks.length;
      if ((previous.blockIndex ?? previous.insertAfter) < index) index += after - before;
    }
    final current = ws.project.artifact(artifact.id);
    if (current == null) return;
    final doc = MarkdownDoc(current.body);
    if (index < 0 || index >= doc.blocks.length) return;
    final block = doc.blocks[index];
    final lines = doc.lines.sublist(block.start, block.end);
    var ownLine = false;
    if (block.anchor != null) {
      if (_anchorOnly.hasMatch(lines.last)) {
        lines.removeLast();
        ownLine = true;
      } else {
        lines[lines.length - 1] = lines.last.replaceFirst(_trailingAnchor, '');
      }
    }
    _setEdit(
      _Edit(
        blockIndex: index,
        insertAfter: index,
        bodyAtStart: current.body,
        original: doc.blockText(block),
        anchor: block.anchor,
        anchorOnOwnLine: ownLine,
        text: lines.join('\n'),
      ),
    );
  }

  void _startInsert(int afterIndex) {
    if (_edit != null) _commit();
    final ws = WorkspaceScope.read(context);
    final body = ws.project.artifact(artifact.id)?.body ?? artifact.body;
    final count = MarkdownDoc(body).blocks.length;
    _setEdit(
      _Edit(
        blockIndex: null,
        insertAfter: afterIndex.clamp(-1, count - 1),
        bodyAtStart: body,
        original: '',
        anchor: null,
        anchorOnOwnLine: false,
        text: '',
      ),
    );
  }

  void _setEdit(_Edit edit) {
    setState(() => _edit = edit);
    edit.focus.addListener(() {
      if (edit.focus.hasFocus || !identical(_edit, edit)) return;
      // Commit after the focus change finishes dispatching: removing the
      // editor while its own focus listeners run breaks re_editor.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(_edit, edit) && !edit.focus.hasFocus) _commit();
      });
      WidgetsBinding.instance.scheduleFrame();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => edit.focus.requestFocus());
  }

  void _cancelEdit() {
    final edit = _edit;
    if (edit == null) return;
    _edit = null;
    if (mounted) setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => edit.dispose());
  }

  void _commit() {
    final edit = _edit;
    if (edit == null) return;
    _edit = null;
    final text = edit.controller.text.trimRight();
    final ws = WorkspaceScope.read(context);
    final current = ws.project.artifact(artifact.id);
    WidgetsBinding.instance.addPostFrameCallback((_) => edit.dispose());
    if (current == null) return;

    var newLines = text.isEmpty ? <String>[] : text.split('\n');
    if (edit.anchor != null && newLines.isNotEmpty) {
      // A code fence or table row can't carry a trailing anchor.
      final lastType = MarkdownDoc(newLines.join('\n')).blocks.lastOrNull?.type;
      if (edit.anchorOnOwnLine || lastType == BlockType.code || lastType == BlockType.table) {
        newLines.add('^${edit.anchor}');
      } else {
        newLines[newLines.length - 1] = '${newLines.last} ^${edit.anchor}';
      }
    }
    final replacement = newLines.join('\n');
    if (edit.blockIndex != null && replacement == edit.original) {
      setState(() {});
      return;
    }
    if (edit.blockIndex == null && newLines.isEmpty) {
      setState(() {});
      return;
    }

    if (current.body == edit.bodyAtStart) {
      final doc = MarkdownDoc(current.body);
      if (edit.blockIndex != null) {
        final block = doc.blocks[edit.blockIndex!];
        doc.replaceLines(block.start, block.end, newLines);
        if (newLines.isEmpty) _collapseBlank(doc, block.start);
      } else {
        final at = doc.blocks.isEmpty || edit.insertAfter < 0
            ? (doc.blocks.isEmpty ? doc.lines.length : doc.blocks.first.start)
            : doc.blocks[edit.insertAfter].end;
        doc.replaceLines(at, at, ['', ...newLines, '']);
        _collapseBlank(doc, at);
      }
      ws.mutate(label: 'Edit', (p) => p.updateArtifact(artifact.id, body: _normalize(doc.text)));
    } else if (edit.blockIndex != null) {
      // Someone else changed the body meanwhile: only apply if our block is
      // still there, unchanged.
      ws.mutate(label: 'Edit text', (p) => p.editBody(artifact.id, edit.original, replacement));
    } else {
      ws.mutate(label: 'Edit', (p) => p.updateArtifact(
          artifact.id,
          body: '${current.body.trimRight()}\n\n$replacement\n',
        ),
      );
    }
  }

  /// Removes doubled blank lines around [at] left by a removal or insertion.
  void _collapseBlank(MarkdownDoc doc, int at) {
    final lines = doc.lines;
    if (lines.length < 2) return;
    for (var i = (at + 2).clamp(0, lines.length - 1); i > 0 && i >= at - 2; i--) {
      if (i < lines.length && lines[i].trim().isEmpty && lines[i - 1].trim().isEmpty) {
        doc.replaceLines(i, i + 1, []);
      }
    }
  }

  String _normalize(String body) {
    final trimmed = body.replaceFirst(RegExp(r'^\s*\n'), '').trimRight();
    return trimmed.isEmpty ? '' : '$trimmed\n';
  }

  // ---------------------------------------------------------------- actions

  Future<void> _blockAction(String action, MarkdownDoc doc, int index) async {
    final ws = WorkspaceScope.read(context);
    final block = doc.blocks[index];
    switch (action) {
      case 'promote':
        final child = ws.mutate(label: 'Promote', (p) => p.promote(artifact.id, blockIndex: index));
        if (child != null) _snack('Promoted to "${child.title}"');
      case 'link':
        final anchor = ws.mutate(label: 'Anchor block', (p) => p.anchorBlock(artifact.id, blockIndex: index));
        if (anchor != null && mounted) {
          await showLinkDialog(context, from: Endpoint(artifact.id, anchor));
        }
      case 'copy':
        final anchor = ws.mutate(label: 'Anchor block', (p) => p.anchorBlock(artifact.id, blockIndex: index));
        if (anchor != null) {
          await Clipboard.setData(ClipboardData(text: '[[${artifact.id}#^$anchor]]'));
          _snack('Link copied');
        }
      case 'comment':
        final anchor = ws.mutate(label: 'Anchor block', (p) => p.anchorBlock(artifact.id, blockIndex: index));
        if (anchor != null) ws.showComments(anchor: anchor);
      case 'insert':
        _startInsert(index);
      case 'delete':
        if (artifact.body != ws.project.artifact(artifact.id)?.body) return;
        final d = MarkdownDoc(artifact.body);
        final b = d.blocks[index];
        d.replaceLines(b.start, b.end, []);
        _collapseBlank(d, b.start);
        ws.mutate(label: 'Edit', (p) => p.updateArtifact(artifact.id, body: _normalize(d.text)));
      case 'open':
        final link = extractLinks(doc.blockText(block)).firstOrNull;
        if (link != null) ws.open(link.target);
      case 'unembed':
        final link = extractLinks(doc.blockText(block)).firstOrNull;
        final title = link == null ? '' : ws.project.artifact(link.target)?.title ?? '';
        final d = MarkdownDoc(artifact.body);
        final b = d.blocks[index];
        d.replaceLines(b.start, b.end, ['- [[${link?.target}|$title]]']);
        ws.mutate(label: 'Edit', (p) => p.updateArtifact(artifact.id, body: _normalize(d.text)));
    }
  }

  void _snack(String message) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
  );

  // ---------------------------------------------------------------- focus

  void _handleFocus(Workspace ws, MarkdownDoc doc) {
    final focus = ws.focus;
    if (focus == null || focus.serial == _handledFocus || focus.artifact != artifact.id) {
      return;
    }
    _handledFocus = focus.serial;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _blockKeys[focus.anchor]?.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.2,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
      setState(() => _highlight = focus.anchor);
      _highlightTimer?.cancel();
      _highlightTimer = Timer(const Duration(milliseconds: 1600), () {
        if (mounted) setState(() => _highlight = null);
      });
    });
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final doc = MarkdownDoc(artifact.body);
    _handleFocus(ws, doc);
    final relationCounts = <String, int>{};
    for (final r in ws.project.relationsOf(artifact.id)) {
      for (final e in [r.from, r.to]) {
        if (e.artifact == artifact.id && e.anchor != null) {
          relationCounts.update(e.anchor!, (n) => n + 1, ifAbsent: () => 1);
        }
      }
    }

    final threadCounts = <String, int>{};
    final quotes = <String, List<String>>{};
    for (final t in ws.project.threadsFor(artifact.id)) {
      if (t.anchor == null) continue;
      threadCounts.update(t.anchor!, (n) => n + 1, ifAbsent: () => 1);
      if (t.quote != null) (quotes[t.anchor!] ??= []).add(t.quote!);
    }

    final edit = _edit;
    final children = <Widget>[];
    if (widget.header != null) children.add(SelectionContainer.disabled(child: widget.header!));
    if (edit != null && edit.blockIndex == null && edit.insertAfter < 0) {
      children.add(_editor(edit));
    }
    final keyed = <String>{};
    for (var i = 0; i < doc.blocks.length; i++) {
      final block = doc.blocks[i];
      // A duplicated anchor (pasted in Source) must not reuse a GlobalKey.
      final key = block.anchor == null || !keyed.add(block.anchor!)
          ? null
          : _blockKeys.putIfAbsent(block.anchor!, GlobalKey.new);
      if (edit != null && edit.blockIndex == i) {
        children.add(_editor(edit));
      } else {
        children.add(
          _BlockTile(
            key: key,
            doc: doc,
            block: block,
            artifact: artifact,
            highlighted: block.anchor != null && block.anchor == _highlight,
            relationCount: block.anchor == null ? 0 : relationCounts[block.anchor] ?? 0,
            threadCount: block.anchor == null ? 0 : threadCounts[block.anchor] ?? 0,
            quotes: block.anchor == null ? const [] : quotes[block.anchor] ?? const [],
            showCommentButton: _selectionBlock == i && _commentable(block),
            onTap: () => _startEdit(i),
            onAction: (action) => _blockAction(action, doc, i),
            onSelection: (selected) => _onBlockSelection(i, selected),
            onArmComment: () => _armedSelection = (i, _selectedText),
            onComment: _commentOnSelection,
          ),
        );
      }
      if (edit != null && edit.blockIndex == null && edit.insertAfter == i) {
        children.add(_editor(edit));
      }
    }
    if (doc.blocks.isEmpty && edit == null) {
      children.add(_EmptyHint(
        onTap: () => _startInsert(-1),
        text: artifact.kind == ArtifactKind.folder ? 'Add a description…' : 'Empty. Click to write.',
      ));
    } else if (edit == null || edit.blockIndex != null) {
      children.add(_AddBlockButton(onTap: () => _startInsert(doc.blocks.length - 1)));
    }

    final linked = {for (final l in extractLinks(artifact.body)) l.target};
    final loose = ws.project.children(artifact.id).where((c) => !linked.contains(c.id)).toList();
    // A folder shows its contents as cards above its description.
    if (loose.isNotEmpty && artifact.kind != ArtifactKind.folder) {
      children.add(_ChildrenList(children: loose));
    }

    return Scrollbar(
      controller: _scroll,
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(16, 0, 24, 120),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            // Dragging selects text (across blocks too); a click still edits.
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.keyM, control: true, alt: true): _commentOnSelection,
              },
              child: SelectionArea(
                onSelectionChanged: (content) => _selectedText = content?.plainText ?? '',
                contextMenuBuilder: (context, region) => AdaptiveTextSelectionToolbar.buttonItems(
                  anchors: region.contextMenuAnchors,
                  buttonItems: [
                    ...region.contextMenuButtonItems,
                    if (_selectionBlock != null)
                      ContextMenuButtonItem(
                        label: 'Comment',
                        onPressed: () {
                          ContextMenuController.removeAny();
                          _commentOnSelection();
                        },
                      ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _editor(_Edit edit) {
    return SelectionContainer.disabled(child: _editorField(edit));
  }

  Widget _editorField(_Edit edit) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(_gutter, 4, 0, 4),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _cancelEdit,
          const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
              edit.focus.unfocus(),
        },
        child: MarkdownEditor(
          controller: edit.controller,
          focusNode: edit.focus,
          grow: true,
          minLines: 2,
          reservedKeys: const [
            SingleActivator(LogicalKeyboardKey.enter, control: true),
            SingleActivator(LogicalKeyboardKey.escape),
          ],
          hint: 'Markdown. Ctrl+Enter or click away to save, Esc to cancel.',
        ),
      ),
    );
  }
}

const _gutter = 28.0;

/// Blocks that can carry a comment thread (and so a quote).
bool _commentable(Block block) => block.type != BlockType.embed && block.type != BlockType.rule;

class _BlockTile extends StatefulWidget {
  const _BlockTile({
    super.key,
    required this.doc,
    required this.block,
    required this.artifact,
    required this.highlighted,
    required this.relationCount,
    required this.threadCount,
    required this.quotes,
    required this.showCommentButton,
    required this.onTap,
    required this.onAction,
    required this.onSelection,
    required this.onArmComment,
    required this.onComment,
  });

  final MarkdownDoc doc;
  final Block block;
  final Artifact artifact;
  final bool highlighted;
  final int relationCount;
  final int threadCount;

  /// Words in this block that open comment threads are about.
  final List<String> quotes;

  /// Whether the text selection starts here, so a comment on it goes here.
  final bool showCommentButton;
  final VoidCallback onTap;
  final void Function(String action) onAction;
  final void Function(bool selected) onSelection;
  final VoidCallback onArmComment;
  final VoidCallback onComment;

  @override
  State<_BlockTile> createState() => _BlockTileState();
}

class _BlockTileState extends State<_BlockTile> {
  bool _hover = false;
  bool _menuOpen = false;
  final _selection = SelectionListenerNotifier();
  bool _selected = false;

  @override
  void initState() {
    super.initState();
    _selection.addListener(_selectionChanged);
  }

  @override
  void dispose() {
    _selection.dispose();
    if (_selected) widget.onSelection(false);
    super.dispose();
  }

  void _selectionChanged() {
    final selected = _selection.registered &&
        _selection.selection.status == SelectionStatus.uncollapsed;
    if (selected == _selected) return;
    _selected = selected;
    widget.onSelection(selected);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final block = widget.block;
    final isEmbed = block.type == BlockType.embed;
    final heading = block.type == BlockType.heading;

    final Widget content = isEmbed
        ? EmbedCard(
            line: widget.doc.blockText(block),
            ancestors: {widget.artifact.id},
            depth: 0,
          )
        : SelectionListener(
            selectionNotifier: _selection,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: MouseRegion(
                cursor: SystemMouseCursors.text,
                child: blockMarkdown(context, widget.doc.blockText(block), highlights: widget.quotes),
              ),
            ),
          );

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        margin: EdgeInsets.only(
          top: heading
              ? (block.level <= 2 ? 18 : 12)
              : block.type == BlockType.listItem
              ? 1
              : 5,
          bottom: block.type == BlockType.listItem ? 1 : 5,
        ),
        decoration: BoxDecoration(
          color: widget.highlighted ? scheme.primaryContainer.withValues(alpha: 0.6) : null,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: _gutter,
              // While text here is selected, the gutter offers to comment on
              // it: in the margin, so the text doesn't reflow mid-drag.
              child: widget.showCommentButton
                  ? Listener(
                      // Captures the selection on press, before the tap resolves.
                      onPointerDown: (_) => widget.onArmComment(),
                      child: IconButton(
                        tooltip: 'Comment on the selected text (Ctrl+Alt+M)',
                        iconSize: 15,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(width: 24, height: 24),
                        style: IconButton.styleFrom(
                          backgroundColor: const Color(0xFFFFE3A3),
                          foregroundColor: const Color(0xFF6B4E00),
                        ),
                        onPressed: widget.onComment,
                        icon: const Icon(Icons.add_comment_outlined),
                      ),
                    )
                  : AnimatedOpacity(
                      opacity: _hover || _menuOpen ? 1 : 0,
                      duration: const Duration(milliseconds: 120),
                      child: _menu(isEmbed),
                    ),
            ),
            Expanded(child: content),
            if (widget.threadCount > 0)
              Padding(
                padding: const EdgeInsets.only(left: 6, top: 2),
                child: Tooltip(
                  message: '${widget.threadCount} open comment thread(s)',
                  child: InkWell(
                    onTap: () => WorkspaceScope.read(context).showComments(),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFE3A3),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.mode_comment_outlined, size: 12, color: Color(0xFF6B4E00)),
                          const SizedBox(width: 2),
                          Text('${widget.threadCount}', style: const TextStyle(fontSize: 11, color: Color(0xFF6B4E00))),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (widget.relationCount > 0)
              Padding(
                padding: const EdgeInsets.only(left: 6, top: 2),
                child: Tooltip(
                  message: '${widget.relationCount} relation(s) on this block',
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.link_rounded, size: 12, color: scheme.onSecondaryContainer),
                        const SizedBox(width: 2),
                        Text(
                          '${widget.relationCount}',
                          style: TextStyle(fontSize: 11, color: scheme.onSecondaryContainer),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _menu(bool isEmbed) {
    final canPromote = !isEmbed && widget.block.type != BlockType.rule;
    return PopupMenuButton<String>(
      tooltip: 'Block actions',
      padding: EdgeInsets.zero,
      iconSize: 16,
      icon: const Icon(Icons.drag_indicator_rounded),
      onOpened: () => setState(() => _menuOpen = true),
      onCanceled: () => setState(() => _menuOpen = false),
      onSelected: (v) {
        setState(() => _menuOpen = false);
        widget.onAction(v);
      },
      itemBuilder: (_) => [
        if (isEmbed) _item('open', Icons.open_in_new_rounded, 'Open'),
        if (isEmbed) _item('unembed', Icons.link_rounded, 'Show as a link instead'),
        if (canPromote)
          _item(
            'promote',
            Icons.call_split_rounded,
            widget.block.type == BlockType.heading
                ? 'Promote section to artifact'
                : 'Promote block to artifact',
          ),
        if (canPromote) _item('link', Icons.add_link_rounded, 'Link this block to…'),
        if (canPromote) _item('copy', Icons.content_copy_rounded, 'Copy link to block'),
        if (canPromote) _item('comment', Icons.add_comment_outlined, 'Comment on this block'),
        const PopupMenuDivider(),
        _item('insert', Icons.add_rounded, 'Insert text below'),
        _item('delete', Icons.delete_outline_rounded, 'Delete block'),
      ],
    );
  }

  PopupMenuItem<String> _item(String value, IconData icon, String label) =>
      PopupMenuItem(
        value: value,
        height: 34,
        child: Row(
          children: [Icon(icon, size: 17), const SizedBox(width: 10), Flexible(child: Text(label, overflow: TextOverflow.ellipsis))],
        ),
      );
}

/// Renders markdown with links wired to the workspace.
Widget blockMarkdown(BuildContext context, String source, {List<String> highlights = const []}) {
  final ws = WorkspaceScope.read(context);
  return MarkdownView(
    source: source,
    titleOf: (id) => ws.project.artifact(id)?.title,
    onWikiLink: (id, anchor) => ws.open(id, anchor: anchor),
    highlights: highlights,
  );
}

/// An embedded artifact (`![[id|Title]]`), shown inline and read-only.
/// Clicking its content opens it for editing.
class EmbedCard extends StatefulWidget {
  const EmbedCard({
    super.key,
    required this.line,
    required this.ancestors,
    required this.depth,
  });

  final String line;
  final Set<String> ancestors;
  final int depth;

  @override
  State<EmbedCard> createState() => _EmbedCardState();
}

class _EmbedCardState extends State<EmbedCard> {
  late bool _expanded = widget.depth == 0;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final link = extractLinks(widget.line).firstOrNull;
    final target = link == null ? null : ws.project.artifact(link.target);
    if (target == null) {
      return Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          border: Border.all(color: scheme.error.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          'Missing embedded artifact ${link?.target ?? ''}',
          style: TextStyle(color: scheme.error),
        ),
      );
    }
    final cycle = widget.ancestors.contains(target.id);
    final childCount = ws.project.children(target.id).length;

    return Container(
      decoration: BoxDecoration(
        color: widget.depth.isEven ? scheme.surfaceContainerLowest : scheme.surfaceContainerLow,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: cycle ? null : () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
              child: Row(
                children: [
                  Icon(
                    _expanded ? Icons.expand_more_rounded : Icons.chevron_right_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  artifactIcon(target, scheme),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      target.title,
                      overflow: TextOverflow.ellipsis,
                      style: titleStyleFor(
                        target,
                        Theme.of(context).textTheme.titleMedium,
                        scheme,
                      ),
                    ),
                  ),
                  if (childCount > 0)
                    Text(
                      '$childCount inside',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  IconButton(
                    tooltip: 'Open',
                    iconSize: 16,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.open_in_new_rounded),
                    onPressed: () => ws.open(target.id),
                  ),
                ],
              ),
            ),
          ),
          if (_expanded && !cycle)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: EmbeddedBody(
                artifact: target,
                ancestors: {...widget.ancestors, target.id},
                depth: widget.depth + 1,
              ),
            ),
        ],
      ),
    );
  }
}

/// Read-only rendering of an artifact inside an embed.
class EmbeddedBody extends StatelessWidget {
  const EmbeddedBody({
    super.key,
    required this.artifact,
    required this.ancestors,
    required this.depth,
  });

  final Artifact artifact;
  final Set<String> ancestors;
  final int depth;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.read(context);
    final doc = MarkdownDoc(artifact.body);
    final children = <Widget>[];
    if (artifact.kind == ArtifactKind.board) {
      children.add(BoardPreview(artifact: artifact, ancestors: ancestors));
    }
    if (artifact.kind == ArtifactKind.kanban) {
      children.add(KanbanPreview(kanbanId: artifact.id));
    }
    final media = artifact.file == null ? null : p.join(ws.project.root, artifact.file!);
    if (media != null && File(media).existsSync()) {
      switch (artifact.kind) {
        case ArtifactKind.pdf:
          children.add(SizedBox(height: 360, child: PdfThumbnail(path: media)));
        case ArtifactKind.video || ArtifactKind.audio:
          children.add(MediaPlayer(path: media, audioOnly: artifact.kind == ArtifactKind.audio));
        default:
      }
    }
    if (artifact.kind == ArtifactKind.image && artifact.file != null) {
      children.add(
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: Image.file(File(p.join(ws.project.root, artifact.file!)), fit: BoxFit.contain),
        ),
      );
    }
    for (final block in doc.blocks) {
      final text = doc.blockText(block);
      children.add(
        Padding(
          padding: EdgeInsets.only(top: block.type == BlockType.heading ? 10 : 4),
          child: block.type == BlockType.embed
              ? EmbedCard(line: text, ancestors: ancestors, depth: depth)
              : GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => ws.open(artifact.id, anchor: block.anchor),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: blockMarkdown(context, text),
                  ),
                ),
        ),
      );
    }
    if (children.isEmpty) {
      children.add(
        Text(
          'Empty',
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }
}

/// Children that the body does not embed or link, so branches created from
/// the tree or by an agent stay visible from their parent.
class _ChildrenList extends StatelessWidget {
  const _ChildrenList({required this.children});
  final List<Artifact> children;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.read(context);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: _gutter, top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'INSIDE',
            style: TextStyle(fontSize: 11, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          for (final c in children)
            InkWell(
              onTap: () => ws.open(c.id),
              borderRadius: BorderRadius.circular(5),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
                child: Row(
                  children: [
                    artifactIcon(c, scheme, size: 15),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        c.title,
                        style: titleStyleFor(c, const TextStyle(fontSize: 13.5), scheme),
                      ),
                    ),
                    if (ws.project.children(c.id).isNotEmpty)
                      Text(
                        '${ws.project.children(c.id).length} inside',
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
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

class _AddBlockButton extends StatelessWidget {
  const _AddBlockButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: _gutter, top: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: onTap,
          icon: const Icon(Icons.add_rounded, size: 16),
          label: const Text('Add text'),
          style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.onTap, required this.text});
  final VoidCallback onTap;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: _gutter, top: 12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Text(
            text,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}
