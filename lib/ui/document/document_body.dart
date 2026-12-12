import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/rendering.dart' show SelectionStatus;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:re_editor/re_editor.dart';

import '../../app/app_state.dart';
import '../board/board_screen.dart';
import '../board/board_canvas.dart';
import '../clipped_text.dart';
import '../editor/markdown_editor.dart';
import '../kanban/kanban_screen.dart';
import '../media.dart';
import '../web_page.dart';
import '../media_import.dart';
import '../../state/workspace.dart';
import '../dialogs.dart';
import '../style.dart';
import 'markdown_view.dart';
import 'outline.dart';
import '../toast.dart';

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

  /// Block indexes of the headings the outline lists, and the one whose
  /// section is at the top of the view.
  List<int> _headings = const [];
  int? _activeHeading;

  Artifact get artifact => widget.artifact;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_trackSection);
  }

  @override
  void didUpdateWidget(DocumentBody old) {
    super.didUpdateWidget(old);
    if (old.artifact.id != widget.artifact.id) {
      _cancelEdit();
      _blockKeys.clear();
      _selectedBlocks.clear();
      _selectionBlock = null;
      _selectedText = '';
      _activeHeading = null;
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

  /// The selection's first block, anchored, and the selected words; null
  /// when nothing commentable is selected.
  (String anchor, String text)? _anchorSelection() {
    final armed = _armedSelection;
    _armedSelection = null;
    final index = armed?.$1 ?? _selectionBlock;
    final text = (armed?.$2 ?? _selectedText).trim();
    if (index == null) return null;
    final ws = WorkspaceScope.read(context);
    final doc = MarkdownDoc(ws.project.artifact(artifact.id)?.body ?? '');
    if (index >= doc.blocks.length || !_commentable(doc.blocks[index])) return null;
    final anchor = ws.mutate(label: 'Anchor block', (p) => p.anchorBlock(artifact.id, blockIndex: index));
    return anchor == null ? null : (anchor, text);
  }

  /// Opens a new comment thread on the selected text, in its first block.
  void _commentOnSelection() {
    final target = _anchorSelection();
    if (target == null) return;
    WorkspaceScope.read(context).showComments(
      anchor: target.$1,
      quote: target.$2.isEmpty ? null : target.$2,
    );
  }

  /// Asks a question about the selected text, linked to its first block,
  /// with the words quoted in its details.
  void _askOnSelection() {
    final target = _anchorSelection();
    if (target != null) _ask(target.$1, quote: target.$2);
  }

  Future<void> _ask(String anchor, {String quote = ''}) async {
    final ws = WorkspaceScope.read(context);
    await createFlow(
      context,
      idea: ProjectSchema.question,
      parent: defaultPlace(ws.project, artifact),
      about: artifact.id,
      aboutAnchor: anchor,
      details: quote.isEmpty ? '' : quote.split('\n').map((l) => '> $l').join('\n'),
    );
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

  // ------------------------------------------------------------------ media

  /// Every block's widget, by index, to find where a drop lands.
  final _tileKeys = <GlobalKey>[];

  /// Whether files are being dragged over the document from the desktop.
  bool _filesOver = false;

  /// The folder new media go in: this one's, or this folder itself.
  String? get _mediaFolder => artifact.kind == ArtifactKind.folder ? artifact.id : artifact.parent;

  /// Brings [items] into the project, next to this document, and embeds
  /// them after block [afterIndex] (-1: at the top; past the end: at the
  /// end): one undo step.
  void _insertMedia(List<IncomingMedia> items, {required int afterIndex}) {
    if (items.isEmpty || !mounted) return;
    if (_edit != null) _commit();
    final ws = WorkspaceScope.read(context);
    ws.mutate(label: mediaLabel(items), (p) {
      final embeds = [for (final m in items) _embed(m.importInto(p, parent: _mediaFolder))];
      return p.updateArtifact(artifact.id, body: withBlocks(p.require(artifact.id).body, embeds, afterIndex: afterIndex));
    });
  }

  /// Files dropped at [global]: embedded after the block they land on (or
  /// above), else at the end.
  void _dropFiles(List<String> paths, Offset global) =>
      _insertMedia([for (final f in paths) IncomingMedia.file(f)], afterIndex: _blockAt(global));

  /// The block something dropped at [global] goes after: the one it lands
  /// on (or the last above it); -1 above them all, past the end below.
  int _blockAt(Offset global) {
    var after = -1;
    for (final (i, key) in _tileKeys.indexed) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      if (box.localToGlobal(Offset.zero).dy <= global.dy) after = i;
    }
    if (after < 0 && _tileKeys.isNotEmpty) {
      final first = _tileKeys.first.currentContext?.findRenderObject() as RenderBox?;
      // Dropped below a document whose blocks are all out of view.
      if (first == null) after = 1 << 30;
    }
    return after;
  }

  /// An artifact dragged from the tree (or a Kanban card) and dropped at
  /// [global]: embedded there.
  void _dropArtifact(String id, Offset global) {
    final ws = WorkspaceScope.read(context);
    final target = ws.project.artifact(id);
    if (target == null || id == artifact.id) return;
    if (_edit != null) _commit();
    final after = _blockAt(global);
    ws.mutate(label: 'Embed', (p) {
      final body = p.require(artifact.id).body;
      return p.updateArtifact(artifact.id, body: withBlocks(body, [_embed(target)], afterIndex: after));
    });
  }

  /// A paste while a block is edited: a picture or copied files become
  /// documents embedded at the cursor; false for anything else.
  Future<bool> _pasteIntoEditor(_Edit edit) async {
    if ((await Clipboard.getData(Clipboard.kTextPlain))?.text?.isNotEmpty ?? false) return false;
    final items = await clipboardMedia();
    if (items.isEmpty || !mounted) return false;
    final ws = WorkspaceScope.read(context);
    final added = ws.mutate(label: mediaLabel(items), (p) => [for (final m in items) m.importInto(p, parent: _mediaFolder)]);
    if (added == null || !identical(_edit, edit)) return true;
    final atLineStart = edit.controller.selection.extentOffset == 0;
    edit.controller.replaceSelection('${atLineStart ? '' : '\n'}${added.map(_embed).join('\n')}\n');
    return true;
  }

  /// A paste on the document (no block edited): a picture or copied files
  /// are embedded at the end.
  Future<void> _pasteOnDocument() async {
    if (_edit != null) return;
    final items = await clipboardMedia();
    _insertMedia(items, afterIndex: 1 << 30);
  }

  String _embed(Artifact a) => embedLine(a.id, a.title);

  /// Asks for something in the project (a document, whiteboard, Kanban,
  /// picture…) and embeds it after block [index].
  Future<void> _pickEmbed(int index) async {
    if (_edit != null) _commit();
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
                hint: 'Embed a document, whiteboard, Kanban, picture or video here…',
                exclude: {artifact.id},
                onPick: (hit) => Navigator.pop(dialogContext, hit.artifact.id),
              ),
            ),
          ),
        ),
      ),
    );
    final target = picked == null ? null : ws.project.artifact(picked);
    if (target == null || !mounted) return;
    ws.mutate(label: 'Embed', (p) {
      final body = p.require(artifact.id).body;
      return p.updateArtifact(artifact.id, body: withBlocks(body, [_embed(target)], afterIndex: index));
    });
  }

  /// Asks for a web address, makes a web page beside this one, and embeds
  /// it after block [index].
  Future<void> _embedWebPage(int index) async {
    if (_edit != null) _commit();
    final url = await askWebAddress(context);
    if (url == null || !mounted) return;
    final ws = WorkspaceScope.read(context);
    ws.mutate(label: 'Embed web page', (p) {
      final page = p.createArtifact(
        title: '',
        kind: ArtifactKind.web,
        url: url,
        parent: artifact.kind == ArtifactKind.folder ? artifact.id : artifact.parent,
      );
      final body = p.require(artifact.id).body;
      return p.updateArtifact(artifact.id, body: withBlocks(body, [_embed(page)], afterIndex: index));
    });
  }

  /// Asks for files and embeds them after block [index].
  Future<void> _pickMedia(int index) async => _insertMedia(await pickMedia(), afterIndex: index);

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
      case 'ask':
        final anchor = ws.mutate(label: 'Anchor block', (p) => p.anchorBlock(artifact.id, blockIndex: index));
        if (anchor != null) await _ask(anchor);
      case 'insert':
        _startInsert(index);
      case 'media':
        await _pickMedia(index);
      case 'embed':
        await _pickEmbed(index);
      case 'mermaid':
        _mermaidToBoard(doc, index);
      case 'web':
        await _embedWebPage(index);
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

  /// Turns the mermaid code block [index] into a whiteboard beside this
  /// page, embedded where the block was; the board's notes keep the source.
  void _mermaidToBoard(MarkdownDoc doc, int index) {
    final ws = WorkspaceScope.read(context);
    final source = mermaidIn(doc.blockText(doc.blocks[index]));
    if (source == null || artifact.body != ws.project.artifact(artifact.id)?.body) return;
    final made = ws.mutate(label: 'Turn into a whiteboard', (p) {
      final chart = MermaidChart.parse(source);
      final made = p.importMermaid(
        source,
        title: chart.title ?? '${artifact.title}: flowchart',
        parent: artifact.kind == ArtifactKind.folder ? artifact.id : artifact.parent,
      );
      final d = MarkdownDoc(p.require(artifact.id).body);
      final b = d.blocks[index];
      d.replaceLines(b.start, b.end, embedLine(made.board.id, made.board.title).split('\n'));
      p.updateArtifact(artifact.id, body: _normalize(d.text));
      return made;
    });
    if (made == null) return;
    _snack(
      made.skipped.isEmpty
          ? 'Now the whiteboard "${made.board.title}"; its notes keep the source'
          : 'Now the whiteboard "${made.board.title}"; left out: ${made.skipped.join(' · ')}',
    );
  }

  void _snack(String message) => showToast(context, message);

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

  // ---------------------------------------------------------------- outline

  /// Marks the section being read: the last heading at or above the top of
  /// the view (near the bottom of the document, the last one in view).
  void _trackSection() {
    if (!_scroll.hasClients || _headings.isEmpty) return;
    final view = _scroll.position.context.notificationContext?.findRenderObject();
    if (view is! RenderBox) return;
    final atEnd = _scroll.position.extentAfter < 4;
    final line = atEnd ? view.size.height * 0.6 : 96.0;
    int? active;
    for (final i in _headings) {
      final box = i < _tileKeys.length ? _tileKeys[i].currentContext?.findRenderObject() : null;
      if (box is! RenderBox || !box.attached) continue;
      if (box.localToGlobal(Offset.zero, ancestor: view).dy > line) break;
      active = i;
    }
    if (active != _activeHeading) setState(() => _activeHeading = active);
  }

  void _jumpToBlock(int index) {
    final ctx = index < _tileKeys.length ? _tileKeys[index].currentContext : null;
    if (ctx == null) return;
    Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    setState(() => _activeHeading = index);
  }

  /// [scroller] with the document's outline beside the text when the window
  /// leaves room for it on the right, else as a button. A document with
  /// fewer than two headings has none.
  Widget _withOutline(MarkdownDoc doc, Widget scroller) {
    final entries = outlineOf(doc);
    _headings = [for (final e in entries) e.block];
    if (entries.length < 2) return scroller;
    return LayoutBuilder(
      builder: (context, c) {
        // The text column is at most 820 wide and centred; the outline takes
        // the margin on its right (none at full width: a button).
        final side = AppScope.pageLayout(context).full ? 0.0 : (c.maxWidth - 820) / 2 - 24;
        final wide = side >= 180;
        return Stack(
          children: [
            Positioned.fill(child: scroller),
            Positioned(
              top: 16,
              right: wide ? 28 : 20,
              width: wide ? (side - 24).clamp(156.0, 260.0) : null,
              child: DocumentOutline(
                entries: entries,
                active: _activeHeading,
                onJump: _jumpToBlock,
                compact: !wide,
                maxHeight: c.maxHeight - 40,
              ),
            ),
          ],
        );
      },
    );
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
    while (_tileKeys.length < doc.blocks.length) {
      _tileKeys.add(GlobalKey());
    }
    _tileKeys.length = doc.blocks.length;
    for (var i = 0; i < doc.blocks.length; i++) {
      final block = doc.blocks[i];
      // A duplicated anchor (pasted in Source) must not reuse a GlobalKey.
      final key = block.anchor == null || !keyed.add(block.anchor!)
          ? null
          : _blockKeys.putIfAbsent(block.anchor!, GlobalKey.new);
      if (edit != null && edit.blockIndex == i) {
        children.add(KeyedSubtree(key: _tileKeys[i], child: _editor(edit)));
      } else {
        children.add(
          KeyedSubtree(
            key: _tileKeys[i],
            child: _BlockTile(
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
      children.add(
        _AddBlockButton(
          onTap: () => _startInsert(doc.blocks.length - 1),
          onEmbed: () => _pickEmbed(doc.blocks.length - 1),
          onMedia: () => _pickMedia(doc.blocks.length - 1),
          onWeb: () => _embedWebPage(doc.blocks.length - 1),
        ),
      );
    }

    // Files dropped from the desktop become documents embedded here.
    final scheme = Theme.of(context).colorScheme;
    return DropTarget(
      // Not behind a window (another document open over this one).
      enable: ModalRoute.isCurrentOf(context) ?? true,
      onDragEntered: (_) => setState(() => _filesOver = true),
      onDragExited: (_) => setState(() => _filesOver = false),
      onDragDone: (d) {
        setState(() => _filesOver = false);
        _dropFiles([for (final f in d.files) f.path], d.globalPosition);
      },
      child: DragTarget<String>(
        onWillAcceptWithDetails: (d) => d.data != artifact.id && WorkspaceScope.read(context).project.artifact(d.data) != null,
        onAcceptWithDetails: (d) => _dropArtifact(d.data, d.offset),
        builder: (context, candidates, _) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: _filesOver || candidates.isNotEmpty ? Border.all(color: scheme.primary, width: 2) : null,
          color: _filesOver || candidates.isNotEmpty ? scheme.primary.withValues(alpha: 0.04) : null,
        ),
        child: _withOutline(doc, Scrollbar(
      controller: _scroll,
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(16, 0, 24, 120),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: AppScope.pageLayout(context).full ? double.infinity : 820),
            // Dragging selects text (across blocks too); a click still edits.
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.keyM, control: true, alt: true): _commentOnSelection,
                const SingleActivator(LogicalKeyboardKey.keyV, control: true): _pasteOnDocument,
              },
              child: SelectionArea(
                onSelectionChanged: (content) => _selectedText = content?.plainText ?? '',
                contextMenuBuilder: (context, region) => AdaptiveTextSelectionToolbar.buttonItems(
                  anchors: region.contextMenuAnchors,
                  buttonItems: [
                    ...region.contextMenuButtonItems,
                    if (_selectionBlock != null) ...[
                      ContextMenuButtonItem(
                        label: 'Comment',
                        onPressed: () {
                          ContextMenuController.removeAny();
                          _commentOnSelection();
                        },
                      ),
                      ContextMenuButtonItem(
                        label: 'Ask a question',
                        onPressed: () {
                          ContextMenuController.removeAny();
                          _askOnSelection();
                        },
                      ),
                    ],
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
        )),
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
          onPaste: () => _pasteIntoEditor(edit),
        ),
      ),
    );
  }
}

const _gutter = 28.0;

/// [body] with [blocks] (one markdown block each) put in after block
/// [afterIndex]: at the top when it is negative, at the end past the last.
@visibleForTesting
String withBlocks(String body, List<String> blocks, {required int afterIndex}) {
  final doc = MarkdownDoc(body);
  final at = doc.blocks.isEmpty
      ? doc.lines.length
      : afterIndex < 0
      ? doc.blocks.first.start
      : doc.blocks[afterIndex.clamp(0, doc.blocks.length - 1)].end;
  final added = ['', for (final b in blocks) ...[b, '']];
  doc.replaceLines(at, at, added);
  // No doubled blank lines where they went in, none at the top or end.
  final lines = [...doc.lines];
  for (var i = (at + added.length + 1).clamp(0, lines.length - 1); i > 0 && i >= at - 1; i--) {
    if (lines[i].trim().isEmpty && lines[i - 1].trim().isEmpty) lines.removeAt(i);
  }
  final text = lines.join('\n').replaceFirst(RegExp(r'^\s*\n'), '').trimRight();
  return text.isEmpty ? '' : '$text\n';
}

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
                      // Centred on the block's first line.
                      child: SizedBox(height: _firstLine(context), child: Center(child: _menu(isEmbed))),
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

  /// The height of the block's first line of text, as MarkdownView sets it.
  double _firstLine(BuildContext context) {
    final block = widget.block;
    if (block.type == BlockType.heading) {
      const sizes = [26.0, 21.0, 17.5, 15.5, 14.5, 14.0];
      return sizes[(block.level - 1).clamp(0, 5)] * 1.3;
    }
    final body = Theme.of(context).textTheme.bodyMedium;
    return (body?.fontSize ?? 14) * (body?.height ?? 1.55);
  }

  /// A flowchart in a ```mermaid block.
  bool get _isMermaid {
    final source = mermaidIn(widget.doc.blockText(widget.block));
    return source != null && MermaidChart.looksLike(source);
  }

  Widget _menu(bool isEmbed) {
    final canPromote = !isEmbed && widget.block.type != BlockType.rule;
    return PopupMenuButton<String>(
      tooltip: 'Block actions',
      padding: EdgeInsets.zero,
      iconSize: 16,
      style: IconButton.styleFrom(
        fixedSize: const Size(24, 24),
        minimumSize: const Size(24, 24),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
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
                ? 'Promote section to document'
                : 'Promote block to document',
          ),
        if (canPromote) _item('link', Icons.add_link_rounded, 'Link this block to…'),
        if (canPromote) _item('copy', Icons.content_copy_rounded, 'Copy link to block'),
        if (canPromote) _item('comment', Icons.add_comment_outlined, 'Comment on this block'),
        if (canPromote) _item('ask', Icons.help_outline_rounded, 'Ask a question about this block'),
        const PopupMenuDivider(),
        if (_isMermaid) _item('mermaid', Icons.account_tree_outlined, 'Turn into a whiteboard'),
        _item('insert', Icons.add_rounded, 'Insert text below'),
        _item('embed', Icons.dashboard_customize_outlined, 'Embed a document, whiteboard or Kanban below…'),
        _item('media', Icons.add_photo_alternate_outlined, 'Insert a picture, video or file below…'),
        _item('web', Icons.public_rounded, 'Embed a web page below…'),
        _item('delete', Icons.delete_outline_rounded, 'Delete block'),
      ],
    );
  }

  PopupMenuItem<String> _item(String value, IconData icon, String label) =>
      PopupMenuItem(
        value: value,
        height: 34,
        child: Row(
          children: [Icon(icon, size: 17), const SizedBox(width: 10), Flexible(child: ClippedText(label))],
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

  /// An embedded whiteboard or Kanban being worked in place, as a nested
  /// card is on a whiteboard: double-click to start, Esc or Done to stop.
  bool _live = false;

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
    final workable = !cycle && (target.kind == ArtifactKind.board || target.kind == ArtifactKind.kanban);
    final live = _live && workable && _expanded;
    void setLive(bool on) => setState(() {
      _live = on;
      if (on) _expanded = true;
    });

    Widget body = EmbeddedBody(
      artifact: target,
      ancestors: {...widget.ancestors, target.id},
      depth: widget.depth + 1,
    );
    if (live) {
      body = CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => setLive(false)},
        child: Focus(
          autofocus: true,
          child: SizedBox(
            height: target.kind == ArtifactKind.kanban ? 620 : 560,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: target.kind == ArtifactKind.kanban
                  ? KanbanScreen(key: ValueKey('embed-kanban-${target.id}'), kanbanId: target.id, inPlace: true)
                  : ColoredBox(
                      color: scheme.surfaceContainerLow,
                      child: BoardCanvas(
                        key: ValueKey('embed-board-${target.id}'),
                        boardId: target.id,
                        depth: 1,
                        ancestors: {...widget.ancestors, target.id},
                        onExit: () => setLive(false),
                      ),
                    ),
            ),
          ),
        ),
      );
    } else if (workable) {
      body = Tooltip(
        message: 'Double-click to work in it here',
        waitDuration: const Duration(milliseconds: 800),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTap: () => setLive(true),
          child: AbsorbPointer(child: body),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: widget.depth.isEven ? scheme.surfaceContainerLowest : scheme.surfaceContainerLow,
        border: Border.all(color: live ? scheme.primary : scheme.outlineVariant, width: live ? 1.5 : 1),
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
                  artifactIcon(context, target),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ClippedText(target.title, style: titleStyleFor(context, target,
                        Theme.of(context).textTheme.titleMedium)),
                  ),
                  if (childCount > 0)
                    Text(
                      '$childCount inside',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  if (workable)
                    live
                        ? TextButton(onPressed: () => setLive(false), child: const Text('Done'))
                        : IconButton(
                            tooltip: 'Work in it here (or double-click it)',
                            iconSize: 16,
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: () => setLive(true),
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
              child: body,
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
    if (artifact.kind == ArtifactKind.web && artifact.url != null) {
      children.add(
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(height: 420, child: WebPageView(url: artifact.url!, title: artifact.title)),
        ),
      );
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
          child: ScreenImage(File(p.join(ws.project.root, artifact.file!))),
        ),
      );
    }
    if (artifact.kind == ArtifactKind.file && isHtmlFile(artifact.file)) {
      children.add(
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 420,
            child: WebPageView(url: fileAddress(p.join(ws.project.root, artifact.file!)), title: artifact.title),
          ),
        ),
      );
    } else if (artifact.kind == ArtifactKind.file && artifact.file != null) {
      children.add(
        Row(
          children: [
            Icon(Icons.insert_drive_file_outlined, size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Flexible(child: ClippedText(p.basename(artifact.file!))),
          ],
        ),
      );
    }
    if (artifact.kind == ArtifactKind.folder) {
      // What the folder holds, each opening on a click.
      final inside = ws.project.children(artifact.id);
      final scheme = Theme.of(context).colorScheme;
      for (final c in inside.take(12)) {
        children.add(
          InkWell(
            onTap: () => ws.open(c.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  artifactIcon(context, c, size: 15),
                  const SizedBox(width: 8),
                  Expanded(child: ClippedText(c.title, maxLines: 1)),
                ],
              ),
            ),
          ),
        );
      }
      if (inside.length > 12) {
        children.add(Text('and ${inside.length - 12} more', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)));
      }
      if (inside.isNotEmpty && doc.blocks.isNotEmpty) children.add(const SizedBox(height: 8));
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

class _AddBlockButton extends StatelessWidget {
  const _AddBlockButton({required this.onTap, required this.onEmbed, required this.onMedia, required this.onWeb});
  final VoidCallback onTap;
  final VoidCallback onEmbed;
  final VoidCallback onMedia;
  final VoidCallback onWeb;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: _gutter, top: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 4,
          children: [
            TextButton.icon(
              onPressed: onTap,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Add text'),
              style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
            ),
            TextButton.icon(
              onPressed: onEmbed,
              icon: const Icon(Icons.dashboard_customize_outlined, size: 16),
              label: const Text('Embed…'),
              style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
            ),
            TextButton.icon(
              onPressed: onMedia,
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 16),
              label: const Text('Picture or video…'),
              style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
            ),
            TextButton.icon(
              onPressed: onWeb,
              icon: const Icon(Icons.public_rounded, size: 16),
              label: const Text('Web page…'),
              style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
            ),
          ],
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
