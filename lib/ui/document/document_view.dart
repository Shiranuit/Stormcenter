import 'dart:io';

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:re_editor/re_editor.dart';

import '../../app/app_state.dart';
import '../board/board_screen.dart';
import '../clipped_text.dart';
import '../editor/markdown_editor.dart';
import '../kanban/kanban_screen.dart';
import '../media.dart';
import '../web_page.dart';

import '../../state/workspace.dart';
import '../dialogs.dart';
import '../fields.dart';
import '../style.dart';
import 'document_body.dart';
import 'questions.dart';

class DocumentView extends StatefulWidget {
  const DocumentView({super.key, this.artifactId});

  /// The artifact to show; by default the one open in the workspace.
  final String? artifactId;

  @override
  State<DocumentView> createState() => _DocumentViewState();
}

class _DocumentViewState extends State<DocumentView> {
  CodeLineEditingController? _source;
  String? _sourceFor;

  @override
  void dispose() {
    _source?.dispose();
    super.dispose();
  }

  void _openSource(Artifact a) {
    _source?.dispose();
    setState(() {
      _source = CodeLineEditingController.fromText(a.body);
      _sourceFor = a.id;
    });
  }

  void _closeSource({required bool save}) {
    final ws = WorkspaceScope.read(context);
    final controller = _source;
    final id = _sourceFor;
    if (save && controller != null && id != null) {
      final text = controller.text.trimRight();
      ws.mutate(label: 'Edit', (p) => p.updateArtifact(id, body: text.isEmpty ? '' : '$text\n'));
    }
    setState(() {
      _source = null;
      _sourceFor = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => controller?.dispose());
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final a = widget.artifactId == null ? ws.current : ws.project.artifact(widget.artifactId!);
    if (a == null) return const _NothingOpen();
    if (_sourceFor != null && _sourceFor != a.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _closeSource(save: true));
    }
    final header = _Header(
      key: ValueKey('header-${a.id}'),
      artifact: a,
      sourceMode: _sourceFor == a.id,
      onToggleSource: () =>
          _sourceFor == a.id ? _closeSource(save: true) : _openSource(a),
    );

    if (_sourceFor == a.id && _source != null) {
      final scheme = Theme.of(context).colorScheme;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 24, 16),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: AppScope.pageLayout(context).full ? double.infinity : 820),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                const SizedBox(height: 8),
                Expanded(
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
                          _closeSource(save: true),
                      const SingleActivator(LogicalKeyboardKey.escape): () =>
                          _closeSource(save: false),
                    },
                    child: MarkdownEditor(
                      controller: _source!,
                      lineNumbers: true,
                      autofocus: true,
                      reservedKeys: const [
                        SingleActivator(LogicalKeyboardKey.keyS, control: true),
                        SingleActivator(LogicalKeyboardKey.escape),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Ctrl+S saves, Esc discards, Ctrl+F finds. Keep anchors (^abc123) in place: links and comments hang on them.',
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final pdf = a.kind == ArtifactKind.pdf && a.file != null ? File(p.join(ws.project.root, a.file!)) : null;
    if (pdf != null && pdf.existsSync()) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: header),
          Expanded(child: PdfFullView(key: ValueKey('pdf-${a.id}'), path: pdf.path)),
        ],
      );
    }

    if (a.kind == ArtifactKind.web) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: header),
          Expanded(child: WebBrowser(key: ValueKey('browser-${a.id}'), artifact: a)),
        ],
      );
    }

    if (a.kind == ArtifactKind.kanban) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: header),
          Expanded(child: KanbanScreen(key: ValueKey('kanban-${a.id}'), kanbanId: a.id)),
        ],
      );
    }

    if (a.kind == ArtifactKind.board) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: header),
          Expanded(child: BoardScreen(key: ValueKey('board-${a.id}'), boardId: a.id)),
        ],
      );
    }

    final preview = _preview(context, ws, a);
    return DocumentBody(
      artifact: a,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          if (a.isQuestion) QuestionBar(question: a),
          QuestionsAbout(artifact: a),
          ?preview,
        ],
      ),
    );
  }

  Widget? _preview(BuildContext context, Workspace ws, Artifact a) {
    final scheme = Theme.of(context).colorScheme;
    final file = a.file == null ? null : File(p.join(ws.project.root, a.file!));
    Widget card(IconData icon, String title, String subtitle) => Padding(
      padding: const EdgeInsets.only(left: 28, top: 12, bottom: 8),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(icon, size: 28, color: scheme.onSurfaceVariant),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  Text(subtitle, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5)),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    switch (a.kind) {
      case ArtifactKind.folder:
        return _FolderContents(folder: a);
      case ArtifactKind.document:
        return null;
      case ArtifactKind.board || ArtifactKind.kanban:
        return null;
      case ArtifactKind.image:
        if (file == null || !file.existsSync()) {
          return card(Icons.broken_image_outlined, 'Image file missing', a.file ?? '');
        }
        return Padding(
          padding: const EdgeInsets.only(left: 28, top: 12, bottom: 8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 560),
              child: ScreenImage(file, alignment: Alignment.centerLeft),
            ),
          ),
        );
      case ArtifactKind.video || ArtifactKind.audio when file != null && file.existsSync():
        return Padding(
          padding: const EdgeInsets.only(left: 28, top: 12, bottom: 8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 560),
            child: MediaPlayer(
              key: ValueKey('media-${a.id}'),
              path: file.path,
              audioOnly: a.kind == ArtifactKind.audio,
            ),
          ),
        );
      case ArtifactKind.file when file != null && isHtmlFile(file.path) && file.existsSync():
        return Padding(
          padding: const EdgeInsets.only(left: 28, top: 12, bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.html_rounded, size: 20, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Flexible(child: ClippedText(p.basename(file.path), style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant))),
                  Text('  ·  ${_size(file.lengthSync())}', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Open in browser',
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    icon: const Icon(Icons.open_in_new_rounded),
                    onPressed: () => openInBrowser(fileAddress(file.path)),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  height: 640,
                  child: WebPageView(key: ValueKey('html-${a.id}'), url: fileAddress(file.path), title: a.title),
                ),
              ),
            ],
          ),
        );
      case _:
        final size = file != null && file.existsSync() ? _size(file.lengthSync()) : 'missing';
        return card(
          kindIcon(a.kind),
          p.basename(a.file ?? ''),
          '${a.kind.name.toUpperCase()} · $size',
        );
    }
  }

  String _size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

class _Header extends StatefulWidget {
  const _Header({
    super.key,
    required this.artifact,
    required this.sourceMode,
    required this.onToggleSource,
  });

  final Artifact artifact;
  final bool sourceMode;
  final VoidCallback onToggleSource;

  @override
  State<_Header> createState() => _HeaderState();
}

class _HeaderState extends State<_Header> {
  late final _title = TextEditingController(text: widget.artifact.title);
  final _titleFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _titleFocus.addListener(() {
      if (!_titleFocus.hasFocus) _saveTitle();
    });
  }

  @override
  void didUpdateWidget(_Header old) {
    super.didUpdateWidget(old);
    if (!_titleFocus.hasFocus && _title.text != widget.artifact.title) {
      _title.text = widget.artifact.title;
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  void _saveTitle() {
    final text = _title.text.trim();
    if (text.isEmpty) {
      _title.text = widget.artifact.title;
      return;
    }
    if (text == widget.artifact.title) return;
    WorkspaceScope.read(context).mutate(
      label: 'Rename',
      (p) => p.updateArtifact(widget.artifact.id, title: text),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final a = widget.artifact;
    final scheme = Theme.of(context).colorScheme;
    final ancestors = ws.project.ancestors(a.id);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);

    return Padding(
      padding: const EdgeInsets.only(left: 28, top: 20, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final x in ancestors) ...[
                InkWell(
                  onTap: () => ws.open(x.id),
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                    child: Text(
                      x.title.length > 48 ? '${x.title.substring(0, 47)}…' : x.title,
                      style: muted,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 14, color: scheme.outline),
              ],
            ],
          ),
          TextField(
            controller: _title,
            focusNode: _titleFocus,
            maxLines: null,
            onSubmitted: (_) => _titleFocus.unfocus(),
            textInputAction: TextInputAction.done,
            style: titleStyleFor(context, a,
              Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
                height: 1.25,
              )),
            decoration: const InputDecoration(
              border: InputBorder.none,
              filled: false,
              contentPadding: EdgeInsets.symmetric(vertical: 6),
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final tag in a.tags)
                Tooltip(
                  message: 'Show everything tagged $tag',
                  child: TagChip(
                    tag: tag,
                    color: tagColor(ws.project, tag),
                    onTap: () => ws.showTag(tag),
                    onDeleted: () => ws.mutate(label: 'Edit', (p) => p.updateArtifact(a.id, tags: [...a.tags]..remove(tag))),
                  ),
                ),
              _HeaderButton(
                icon: Icons.sell_outlined,
                label: 'Tag',
                onPressed: () async {
                  final tag = await pickTag(context, exclude: a.tags.toSet());
                  if (tag == null || a.tags.contains(tag)) return;
                  ws.mutate(label: 'Edit', (p) => p.updateArtifact(a.id, tags: [...a.tags, tag]));
                },
              ),
              if (a.kind == ArtifactKind.document && !FieldsPanel.shows(ws.project.schema, a))
                Builder(
                  builder: (button) => _HeaderButton(
                    icon: Icons.category_outlined,
                    label: 'Template',
                    tooltip: 'What this document is: an idea, a question… Its template gives its fields.',
                    onPressed: () {
                      final box = button.findRenderObject()! as RenderBox;
                      pickTypeFlow(button, a, box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                    },
                  ),
                ),
              if (a.kind == ArtifactKind.folder) NewInsideButton(parent: a),
              _HeaderButton(
                icon: questionIcon,
                label: 'Ask',
                tooltip: a.kind == ArtifactKind.folder
                    ? 'New question in this folder'
                    : 'New question about this, linked to it',
                onPressed: () => createFlow(
                  context,
                  idea: ProjectSchema.question,
                  parent: defaultPlace(ws.project, a),
                  about: a.kind == ArtifactKind.folder ? null : a.id,
                ),
              ),
              _HeaderButton(
                icon: Icons.add_link_rounded,
                label: 'Link',
                onPressed: () => showLinkDialog(context, from: Endpoint(a.id)),
              ),
              _HeaderButton(
                icon: widget.sourceMode ? Icons.check_rounded : Icons.code_rounded,
                label: widget.sourceMode ? 'Done' : 'Source',
                onPressed: widget.onToggleSource,
              ),
              if (a.kind == ArtifactKind.document) const PageLayoutButton(),
              FutureBuilder<String?>(
                future: vsCodeCommand,
                builder: (context, snap) {
                  final command = snap.data;
                  final path = ws.project.pathOf(a.id);
                  if (command == null || path == null) return const SizedBox.shrink();
                  return _HeaderButton(
                    icon: Icons.open_in_new_rounded,
                    label: 'VS Code',
                    onPressed: () => openInVsCode(command, path),
                  );
                },
              ),
            ],
          ),
          if (FieldsPanel.shows(ws.project.schema, a) && !AppScope.pageLayout(context).panel) FieldsPanel(artifact: a),
          const SizedBox(height: 10),
          const Divider(),
        ],
      ),
    );
  }
}

/// Opens the page's layout (its properties in the page or in the side
/// panel, a reading column or the whole width) in the side panel's View
/// tab.
class PageLayoutButton extends StatelessWidget {
  const PageLayoutButton({super.key});

  @override
  Widget build(BuildContext context) => _HeaderButton(
    icon: Icons.view_sidebar_outlined,
    label: 'Layout',
    tooltip: 'Page layout, in the View tab of the side panel',
    onPressed: () => WorkspaceScope.read(context).showViewSettings(),
  );
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({required this.icon, required this.label, required this.onPressed, this.tooltip});

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final button = TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
        visualDensity: VisualDensity.compact,
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

/// "Add ▾": a folder, note, whiteboard or Kanban inside [parent].
class NewInsideButton extends StatelessWidget {
  const NewInsideButton({super.key, required this.parent, this.label = 'Add'});

  final Artifact parent;
  final String label;

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      builder: (context, controller, _) => _HeaderButton(
        icon: Icons.add_rounded,
        label: label,
        tooltip: 'Create something inside “${parent.title}”',
        onPressed: () => controller.isOpen ? controller.close() : controller.open(),
      ),
      menuChildren: [
        for (final (kind, icon) in const [
          (ArtifactKind.folder, Icons.create_new_folder_outlined),
          (ArtifactKind.document, Icons.note_add_outlined),
          (ArtifactKind.board, Icons.dashboard_customize_outlined),
          (ArtifactKind.kanban, Icons.view_kanban_outlined),
          (ArtifactKind.web, Icons.public_rounded),
        ])
          MenuItemButton(
            leadingIcon: Icon(icon, size: 18),
            onPressed: () => createFlow(context, kind: kind, parent: parent.id),
            child: Text(kindLabel(kind)),
          ),
      ],
    );
  }
}

/// What a folder holds, as cards to open.
class _FolderContents extends StatelessWidget {
  const _FolderContents({required this.folder});
  final Artifact folder;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final inside = ws.project.children(folder.id);
    if (inside.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(left: 28, top: 12, bottom: 8),
        child: Text(
          'This folder is empty. Use Add above, or drag things onto it in the tree.',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(left: 28, top: 12, bottom: 12),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final c in inside)
            SizedBox(
              width: 240,
              child: Material(
                color: scheme.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: BorderSide(color: scheme.outlineVariant),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => ws.open(c.id),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        artifactIcon(context, c, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ClippedText(c.title, maxLines: 2, style: titleStyleFor(context, c, const TextStyle(fontWeight: FontWeight.w500))),
                              Text(
                                _describe(ws.project, c),
                                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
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
      ),
    );
  }

  static String _describe(Project project, Artifact a) {
    final n = project.children(a.id).length;
    final state = project.schema.type(a.type)?.status(a.status)?.name;
    final what = state == null ? kindLabel(a.kind) : '${kindLabel(a.kind)} · $state';
    return n == 0 ? what : '$what · $n inside';
  }
}

class _NothingOpen extends StatelessWidget {
  const _NothingOpen();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(color: scheme.onSurfaceVariant);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.bubble_chart_outlined, size: 48, color: scheme.outlineVariant),
          const SizedBox(height: 12),
          Text('Pick something in the tree, or press Ctrl+K to search.', style: muted),
        ],
      ),
    );
  }
}

/// Shows artifact [id] in a window over the current page (a whiteboard,
/// usually), so it can be read and edited without leaving it. Clicking
/// outside or Esc closes it; following a link inside opens that page and
/// closes the window.
Future<void> showArtifactWindow(BuildContext context, String id) {
  final ws = WorkspaceScope.read(context);
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (_) => WorkspaceScope(workspace: ws, child: _ArtifactWindow(id: id)),
  );
}

/// A document over the page. Links followed inside it open in it, with a
/// way back; it can fill the window, or become the page.
class _ArtifactWindow extends StatefulWidget {
  const _ArtifactWindow({required this.id});
  final String id;

  @override
  State<_ArtifactWindow> createState() => _ArtifactWindowState();
}

class _ArtifactWindowState extends State<_ArtifactWindow> {
  late final Workspace _ws = WorkspaceScope.read(context);
  late final String? _page = _ws.current?.id;
  bool Function(String id)? _previous;
  final _trail = <String>[];
  bool _full = false;

  String get _shown => _trail.last;

  @override
  void initState() {
    super.initState();
    _trail.add(widget.id);
    _previous = _ws.openInWindow;
    _ws.openInWindow = (id) {
      if (_ws.project.artifact(id)?.kind != ArtifactKind.document) return false;
      if (id != _shown) setState(() => _trail.add(id));
      return true;
    };
  }

  @override
  void dispose() {
    _ws.openInWindow = _previous;
    super.dispose();
  }

  void _back() {
    if (_trail.length > 1) setState(_trail.removeLast);
  }

  void _close() {
    if (mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return ListenableBuilder(
      listenable: _ws,
      builder: (context, _) {
        _trail.removeWhere((id) => _ws.project.artifact(id) == null);
        // Opening something else as the page means the window has done its job.
        if (_ws.current?.id != _page || _trail.isEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _close());
          return const SizedBox.shrink();
        }
        final previous = _trail.length > 1 ? _ws.project.artifact(_trail[_trail.length - 2]) : null;
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): _back,
          },
          child: Dialog(
            insetPadding: _full ? const EdgeInsets.all(8) : const EdgeInsets.all(24),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: _full ? size.width : (size.width * 0.8).clamp(480, 1000),
              height: _full ? size.height : size.height * 0.86,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: DocumentView(key: ValueKey(_shown), artifactId: _shown),
                    ),
                  ),
                  if (previous != null)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: TextButton.icon(
                        icon: const Icon(Icons.arrow_back_rounded, size: 18),
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 220),
                          child: ClippedText(previous.title),
                        ),
                        onPressed: _back,
                      ),
                    ),
                  Positioned(
                    right: 8,
                    top: 8,
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: _full ? 'Smaller window' : 'Fill the window',
                          icon: Icon(_full ? Icons.close_fullscreen_rounded : Icons.fullscreen_rounded, size: 20),
                          onPressed: () => setState(() => _full = !_full),
                        ),
                        IconButton(
                          tooltip: 'Open as the page',
                          icon: const Icon(Icons.open_in_new_rounded, size: 18),
                          onPressed: () => _ws.open(_shown, page: true),
                        ),
                        IconButton(
                          tooltip: 'Close (Esc)',
                          icon: const Icon(Icons.close_rounded, size: 20),
                          onPressed: _close,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
