import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../state/workspace.dart';
import 'style.dart';

const suggestedRelationTypes = [
  'related',
  'expands',
  'questions',
  'answers',
  'contradicts',
  'depends-on',
  'alternative-to',
  'example-of',
  'highlights',
];

Future<String?> promptText(
  BuildContext context, {
  required String title,
  String? initial,
  String? hint,
  String action = 'OK',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _PromptDialog(title: title, initial: initial, hint: hint, action: action),
  );
}

/// Owns its controller, so it's disposed with the route rather than when
/// [showDialog] completes: the dialog still rebuilds during its exit animation.
class _PromptDialog extends StatefulWidget {
  const _PromptDialog({required this.title, this.initial, this.hint, required this.action});

  final String title;
  final String? initial;
  final String? hint;
  final String action;

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: TextField(
          controller: _controller,
          autofocus: true,
          decoration: InputDecoration(hintText: widget.hint),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(widget.action),
        ),
      ],
    );
  }
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  String action = 'Confirm',
  bool destructive = false,
}) async {
  final scheme = Theme.of(context).colorScheme;
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SizedBox(width: 420, child: Text(message)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(
          style: destructive ? FilledButton.styleFrom(backgroundColor: scheme.error) : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return result ?? false;
}

// ------------------------------------------------------------------ search

/// A search field with keyboard-navigable results.
class ArtifactSearch extends StatefulWidget {
  const ArtifactSearch({
    super.key,
    required this.onPick,
    this.exclude = const {},
    this.hint = 'Search titles and text…',
    this.maxHeight = 420,
  });

  final void Function(SearchHit hit) onPick;
  final Set<String> exclude;
  final String hint;
  final double maxHeight;

  @override
  State<ArtifactSearch> createState() => _ArtifactSearchState();
}

class _ArtifactSearchState extends State<ArtifactSearch> {
  final _query = TextEditingController();
  int _index = 0;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<SearchHit> _hits(Project project) {
    final q = _query.text.trim();
    final hits = q.isEmpty
        ? [
            for (final a in project.artifacts.toList()
              ..sort((a, b) => b.updated.compareTo(a.updated)))
              SearchHit(a, 0, null, null),
          ]
        : project.search(q, limit: 60);
    return hits.where((h) => !widget.exclude.contains(h.artifact.id)).take(40).toList();
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final hits = _hits(ws.project);
    if (_index >= hits.length) _index = hits.isEmpty ? 0 : hits.length - 1;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                setState(() => _index = (_index + 1).clamp(0, hits.length - 1)),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                setState(() => _index = (_index - 1).clamp(0, hits.length - 1)),
          },
          child: TextField(
            controller: _query,
            autofocus: true,
            decoration: InputDecoration(
              hintText: widget.hint,
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onChanged: (_) => setState(() => _index = 0),
            onSubmitted: (_) {
              if (hits.isNotEmpty) widget.onPick(hits[_index]);
            },
          ),
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: widget.maxHeight),
          child: hits.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('No matches', style: TextStyle(color: scheme.onSurfaceVariant)),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: hits.length,
                  itemBuilder: (context, i) {
                    final h = hits[i];
                    final parent = h.artifact.parent == null
                        ? null
                        : ws.project.artifact(h.artifact.parent!);
                    return Material(
                      color: i == _index ? scheme.secondaryContainer : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => widget.onPick(h),
                        onHover: (v) {
                          if (v) setState(() => _index = i);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: artifactIcon(h.artifact, scheme),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      h.artifact.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w500),
                                    ),
                                    if (parent != null)
                                      Text(
                                        'in ${parent.title}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                                      ),
                                    if (h.snippet != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Text(
                                          h.snippet!.replaceAll(RegExp(r'\*\*|__|`'), ''),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                                        ),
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
                ),
        ),
      ],
    );
  }
}

Future<void> showSearchPalette(BuildContext context) {
  final ws = WorkspaceScope.read(context);
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => WorkspaceScope(
      workspace: ws,
      child: Dialog(
        alignment: const Alignment(0, -0.6),
        child: SizedBox(
          width: 620,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: ArtifactSearch(
              onPick: (hit) {
                Navigator.pop(dialogContext);
                ws.open(hit.artifact.id, anchor: hit.anchor);
              },
            ),
          ),
        ),
      ),
    ),
  );
}

// -------------------------------------------------------------------- link

Future<void> showLinkDialog(BuildContext context, {required Endpoint from}) {
  final ws = WorkspaceScope.read(context);
  return showDialog<void>(
    context: context,
    builder: (_) => WorkspaceScope(workspace: ws, child: _LinkDialog(from: from)),
  );
}

class _LinkDialog extends StatefulWidget {
  const _LinkDialog({required this.from});
  final Endpoint from;

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  Artifact? _target;
  bool _outgoing = true;
  // Owned by the Autocomplete field; captured so _create can read it.
  TextEditingController? _typeField;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _create() {
    final target = _target;
    if (target == null) return;
    final ws = WorkspaceScope.read(context);
    final here = widget.from;
    final there = Endpoint(target.id);
    final note = _note.text.trim();
    final r = ws.mutate(label: 'Link', (p) => p.link(
        _outgoing ? here : there,
        _outgoing ? there : here,
        type: _typeField?.text.trim() ?? 'related',
        note: note.isEmpty ? null : note,
      ),
    );
    if (r != null) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final source = ws.project.artifact(widget.from.artifact);
    final types = {
      ...suggestedRelationTypes,
      for (final r in ws.project.relations) r.type,
    }.toList();

    return AlertDialog(
      title: const Text('Add relation'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.from.anchor == null
                  ? 'From "${source?.title}"'
                  : 'From a block in "${source?.title}"',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            if (_target == null)
              ArtifactSearch(
                hint: 'Find the other side…',
                maxHeight: 260,
                exclude: {widget.from.artifact},
                onPick: (hit) => setState(() => _target = hit.artifact),
              )
            else ...[
              Row(
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: true, label: Text('This → other')),
                      ButtonSegment(value: false, label: Text('Other → this')),
                    ],
                    selected: {_outgoing},
                    showSelectedIcon: false,
                    onSelectionChanged: (s) => setState(() => _outgoing = s.first),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: artifactIcon(_target!, scheme, size: 20),
                title: Text(_target!.title),
                trailing: TextButton(
                  onPressed: () => setState(() => _target = null),
                  child: const Text('Change'),
                ),
              ),
              const SizedBox(height: 8),
              Autocomplete<String>(
                initialValue: const TextEditingValue(text: 'related'),
                optionsBuilder: (v) => types.where(
                  (t) => t.contains(v.text.trim().toLowerCase()),
                ),
                fieldViewBuilder: (context, controller, focus, onSubmit) {
                  _typeField = controller;
                  return TextField(
                    controller: controller,
                    focusNode: focus,
                    decoration: const InputDecoration(labelText: 'Type'),
                  );
                },
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _note,
                decoration: const InputDecoration(labelText: 'Note (optional)'),
                onSubmitted: (_) => _create(),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _target == null ? null : _create,
          child: const Text('Create'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- creation

Future<void> createArtifactFlow(
  BuildContext context, {
  String? parent,
  ArtifactKind kind = ArtifactKind.note,
}) async {
  final ws = WorkspaceScope.read(context);
  final title = await promptText(
    context,
    title: switch (kind) {
      ArtifactKind.board => 'New whiteboard',
      ArtifactKind.kanban => 'New Kanban',
      _ => 'New note',
    },
    hint: 'Title',
    action: 'Create',
  );
  if (title == null || title.trim().isEmpty) return;
  final a = ws.mutate(label: 'Create', (p) => p.createArtifact(title: title.trim(), parent: parent, kind: kind),
  );
  if (a != null) ws.open(a.id);
}

Future<void> importFlow(BuildContext context) async {
  final ws = WorkspaceScope.read(context);
  final files = await openFiles(
    acceptedTypeGroups: const [
      XTypeGroup(label: 'All supported', extensions: [
        'md', 'markdown', 'txt', 'png', 'jpg', 'jpeg', 'gif', 'webp', 'svg',
        'pdf', 'mp4', 'webm', 'mov', 'mkv', 'mp3', 'wav', 'ogg', 'flac', 'm4a',
      ]),
      XTypeGroup(label: 'Any file'),
    ],
  );
  if (files.isEmpty || !context.mounted) return;
  final markdown = files.where((f) => const {'.md', '.markdown'}.contains(p.extension(f.path).toLowerCase())).toList();
  final current = ws.current;

  var underCurrent = current != null;
  var split = true;
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text('Import ${files.length} file${files.length == 1 ? '' : 's'}'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final f in files.take(6))
                Text('• ${p.basename(f.path)}', overflow: TextOverflow.ellipsis),
              if (files.length > 6) Text('… and ${files.length - 6} more'),
              const SizedBox(height: 12),
              if (current != null)
                RadioGroup<bool>(
                  groupValue: underCurrent,
                  onChanged: (v) => setState(() => underCurrent = v ?? false),
                  child: Column(
                    children: [
                      RadioListTile<bool>(
                        value: true,
                        dense: true,
                        title: Text('Inside "${current.title}"', overflow: TextOverflow.ellipsis),
                      ),
                      const RadioListTile<bool>(
                        value: false,
                        dense: true,
                        title: Text('At the top level'),
                      ),
                    ],
                  ),
                ),
              if (markdown.isNotEmpty)
                CheckboxListTile(
                  value: split,
                  dense: true,
                  onChanged: (v) => setState(() => split = v ?? true),
                  title: const Text('Split markdown into a tree by headings'),
                  subtitle: const Text('## and ### sections become their own artifacts'),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Import')),
        ],
      ),
    ),
  );
  if (go != true) return;

  final parent = underCurrent ? current?.id : null;
  final created = ws.mutate(label: 'Import', (project) {
    final out = <Artifact>[];
    final others = files.map((f) => f.path).toList();
    if (split && markdown.isNotEmpty) {
      final report = importMarkdownFiles(project, [for (final f in markdown) f.path], parent: parent);
      out.addAll(report.created.where((a) => a.parent == parent));
      others.removeWhere((path) => markdown.any((m) => m.path == path));
    }
    for (final path in others) {
      out.add(project.importFile(path, parent: parent));
    }
    return out;
  });
  if (created != null && created.isNotEmpty) ws.open(created.first.id);
}
