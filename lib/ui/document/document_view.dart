import 'dart:io';

import 'package:stormcenter_core/stormcenter_core.dart';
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
import 'document_body.dart';

class DocumentView extends StatefulWidget {
  const DocumentView({super.key});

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
    final a = ws.current;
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
            constraints: const BoxConstraints(maxWidth: 820),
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
        children: [header, ?preview],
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
      case ArtifactKind.note:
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
              child: Image.file(file, fit: BoxFit.contain, alignment: Alignment.centerLeft),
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
            style: titleStyleFor(
              a,
              Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
                height: 1.25,
              ),
              scheme,
            ),
            decoration: const InputDecoration(
              border: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(vertical: 6),
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusButton(artifact: a),
              for (final tag in a.tags)
                InputChip(
                  label: Text('#$tag'),
                  labelStyle: const TextStyle(fontSize: 12),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onDeleted: () => ws.mutate(label: 'Edit', (p) => p.updateArtifact(a.id, tags: [...a.tags]..remove(tag)),
                  ),
                ),
              ActionChip(
                avatar: const Icon(Icons.sell_outlined, size: 14),
                label: const Text('Tag'),
                labelStyle: const TextStyle(fontSize: 12),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onPressed: () async {
                  final tag = await promptText(context, title: 'Add tag', hint: 'e.g. combat');
                  final clean = tag?.trim().replaceAll(RegExp(r'^#|\s+'), '');
                  if (clean == null || clean.isEmpty || a.tags.contains(clean)) return;
                  ws.mutate(label: 'Edit', (p) => p.updateArtifact(a.id, tags: [...a.tags, clean]));
                },
              ),
              const SizedBox(width: 8),
              _HeaderButton(
                icon: Icons.add_rounded,
                label: 'Child',
                onPressed: () => createArtifactFlow(context, parent: a.id),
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
          const SizedBox(height: 10),
          const Divider(),
        ],
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: onPressed,
    icon: Icon(icon, size: 16),
    label: Text(label),
    style: TextButton.styleFrom(
      foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
      visualDensity: VisualDensity.compact,
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
    ),
  );
}

/// Status chip that opens a menu to change it.
class StatusButton extends StatelessWidget {
  const StatusButton({super.key, required this.artifact});
  final Artifact artifact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ws = WorkspaceScope.read(context);
    final color = statusColor(artifact.status, scheme);
    return PopupMenuButton<ArtifactStatus>(
      tooltip: 'Status',
      onSelected: (s) => ws.mutate(label: 'Edit', (p) => p.updateArtifact(artifact.id, status: s)),
      itemBuilder: (_) => [
        for (final s in ArtifactStatus.values)
          PopupMenuItem(
            value: s,
            height: 34,
            child: Row(
              children: [
                Icon(statusIcon(s), size: 17, color: statusColor(s, scheme)),
                const SizedBox(width: 10),
                Flexible(child: Text(statusLabel(s), overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(statusIcon(artifact.status), size: 14, color: color),
            const SizedBox(width: 5),
            Text(
              statusLabel(artifact.status),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: color),
            ),
            Icon(Icons.arrow_drop_down_rounded, size: 16, color: color),
          ],
        ),
      ),
    );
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
