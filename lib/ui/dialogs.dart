import 'dart:math' as math;
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app/theme.dart';
import '../state/workspace.dart';
import 'style.dart';
import 'query_field.dart';
import 'toast.dart';
import 'web_page.dart' show newWebPageFlow;

const suggestedRelationTypes = [
  'related',
  'expands',
  'questions',
  'shapes',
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
/// Something besides artifacts a search can find: a frame or a note on a
/// board. Found by the words of its [title] and [text].
typedef SearchExtra = ({String id, String title, String? detail, String text, IconData icon});

class ArtifactSearch extends StatefulWidget {
  const ArtifactSearch({
    super.key,
    required this.onPick,
    this.exclude = const {},
    this.hint = 'Search titles, text or an id; filter with #tag, status:open, priority:P1…',
    this.maxHeight = 420,
    this.initialQuery = '',
    this.only,
    this.extras = const [],
    this.onPickExtra,
  });

  /// Listed above the artifacts when the words typed are in them (all of
  /// them, up to a few, before anything is typed).
  final List<SearchExtra> extras;
  final void Function(String id)? onPickExtra;

  final void Function(SearchHit hit) onPick;
  final Set<String> exclude;

  /// When given, only these artifacts are found (the cards of a board).
  final Set<String>? only;
  final String hint;
  final double maxHeight;
  final String initialQuery;

  @override
  State<ArtifactSearch> createState() => _ArtifactSearchState();
}

class _ArtifactSearchState extends State<ArtifactSearch> {
  late final _query = QueryController(
    () => WorkspaceScope.read(context).project,
    text: widget.initialQuery.isEmpty ? '' : '${widget.initialQuery} ',
  );
  int _index = 0;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<SearchExtra> _extras() {
    if (widget.extras.isEmpty) return const [];
    final words = _query.text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    // Filters (#tag, status:open) are for documents.
    if (words.any((w) => w.startsWith('#') || w.contains(':'))) return const [];
    return widget.extras
        .where((e) {
          final text = '${e.title} ${e.text}'.toLowerCase();
          return words.every(text.contains);
        })
        .take(words.isEmpty ? 12 : 20)
        .toList();
  }

  List<SearchHit> _hits(Project project) {
    // `#tag`, `status:open`, `priority:none`, `in:Folder`, `title:x`,
    // `"a phrase"`, `-word`... (see Project.parseQuery); filters alone list
    // the latest changed first.
    final q = project.parseQuery(_query.text);
    final hits = project.find(q, limit: 200, sort: q.filtersOnly ? 'updated' : 'relevance').hits;
    return hits
        .where((h) => !widget.exclude.contains(h.artifact.id) && (widget.only?.contains(h.artifact.id) ?? true))
        .take(40)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final extras = _extras();
    final hits = _hits(ws.project);
    final count = extras.length + hits.length;
    if (_index >= count) _index = count == 0 ? 0 : count - 1;
    void pick(int i) => i < extras.length ? widget.onPickExtra?.call(extras[i].id) : widget.onPick(hits[i - extras.length]);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                setState(() => _index = (_index + 1).clamp(0, math.max(0, count - 1))),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                setState(() => _index = (_index - 1).clamp(0, math.max(0, count - 1))),
          },
          child: QueryField(
            controller: _query,
            autofocus: true,
            hint: widget.hint,
            onChanged: (_) => setState(() => _index = 0),
            onSubmitted: (_) {
              if (count > 0) pick(_index);
            },
          ),
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: widget.maxHeight),
          child: count == 0
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('No matches', style: TextStyle(color: scheme.onSurfaceVariant)),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: count,
                  itemBuilder: (context, i) {
                    if (i < extras.length) {
                      final e = extras[i];
                      return Material(
                        color: i == _index ? scheme.secondaryContainer : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () => pick(i),
                          onHover: (v) {
                            if (v) setState(() => _index = i);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            child: Row(
                              children: [
                                Icon(e.icon, size: 18, color: scheme.onSurfaceVariant),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    e.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w500),
                                  ),
                                ),
                                if (e.detail != null)
                                  Text(e.detail!, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    final h = hits[i - extras.length];
                    final parent = h.artifact.parent == null
                        ? null
                        : ws.project.artifact(h.artifact.parent!);
                    return Material(
                      color: i == _index ? scheme.secondaryContainer : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => pick(i),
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
                                child: artifactIcon(context, h.artifact),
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
                                    if (h.artifact.tags.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 3),
                                        child: Wrap(
                                          spacing: 4,
                                          runSpacing: 4,
                                          children: [
                                            for (final t in h.artifact.tags)
                                              TagChip(tag: t, color: tagColor(ws.project, t), dense: true),
                                          ],
                                        ),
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

/// Finds a card on a board: a search over [cards] (artifact ids) only,
/// the latest changed first until something is typed. [onPick] gets the
/// artifact picked.
Future<void> showCardSearch(
  BuildContext context, {
  required Set<String> cards,
  required void Function(String id) onPick,
  List<SearchExtra> extras = const [],
}) {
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
              only: cards,
              extras: extras,
              hint: 'Find a card or a frame on this board: title, text or id',
              onPick: (hit) {
                Navigator.pop(dialogContext);
                onPick(hit.artifact.id);
              },
              onPickExtra: (id) {
                Navigator.pop(dialogContext);
                onPick(id);
              },
            ),
          ),
        ),
      ),
    ),
  );
}

/// The search palette (Ctrl+K). [query] prefills it, e.g. `#combat`.
Future<void> showSearchPalette(BuildContext context, {String query = ''}) {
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
              initialQuery: query,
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
                leading: artifactIcon(context, _target!, size: 20),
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

/// Where something new goes when nothing says otherwise: into the open
/// folder, else into the folder holding what's open, else the top level.
String? defaultPlace(Project project, Artifact? current) {
  if (current == null) return null;
  if (current.kind == ArtifactKind.folder) return current.id;
  return project.folderOf(current.id)?.id;
}

/// A destination in the tree: the top level (null id) or a folder.
class Place {
  const Place(this.id, this.label, {this.depth = 0, this.icon = Icons.folder_outlined});
  final String? id;
  final String label;
  final int depth;
  final IconData icon;
}

/// The top level, then every folder as an indented tree.
List<Place> placesIn(Project project) {
  final out = <Place>[const Place(null, 'Top level', icon: Icons.home_outlined)];
  void walk(String? parent, int depth) {
    for (final a in project.children(parent)) {
      if (a.kind != ArtifactKind.folder) continue;
      out.add(Place(a.id, a.title, depth: depth));
      walk(a.id, depth + 1);
    }
  }

  walk(null, 0);
  return out;
}

/// Creates a [kind] artifact through one dialog: its title, which folder
/// it goes in ([parent] preselects one, [topLevel] the top level; by
/// default it is [defaultPlace]).
///
/// With [idea] set to [ProjectSchema.question] or [ProjectSchema.parked], it
/// creates a question, or an idea parked, instead, with optional details and the
/// document it is about ([about] preselects one, [aboutAnchor] a block in
/// it), linked `questions` or `related`. [details] prefills the details,
/// e.g. with quoted words. Those don't open once created, so whatever you
/// were reading stays in front of you; everything else opens.
Future<Artifact?> createFlow(
  BuildContext context, {
  ArtifactKind kind = ArtifactKind.document,
  String? idea,
  String? parent,
  bool topLevel = false,
  String? about,
  String? aboutAnchor,
  String details = '',
  String? template,
  String? type,
}) async {
  // A web page is its address.
  if (kind == ArtifactKind.web) return newWebPageFlow(context, parent: parent, topLevel: topLevel);
  final ws = WorkspaceScope.read(context);
  final result = await showDialog<_NewArtifact>(
    context: context,
    builder: (_) => WorkspaceScope(
      workspace: ws,
      child: _CreateDialog(
        kind: kind,
        idea: idea,
        place: topLevel ? null : parent ?? defaultPlace(ws.project, ws.current),
        about: about,
        details: details,
        template: template,
        type: type,
      ),
    ),
  );
  if (result == null) return null;
  final noun = switch (idea) {
    ProjectSchema.question => 'Question',
    ProjectSchema.parked => 'Parked idea',
    _ when type != null => ws.project.schema.type(type)?.name ?? type,
    _ => kindLabel(kind),
  };
  // The block only counts while the document it is in is still chosen.
  final anchor = result.about == about ? aboutAnchor : null;
  final created = ws.mutate(label: 'New ${noun.toLowerCase()}', (p) {
    if (idea == ProjectSchema.question) {
      return p.ask(
        result.title,
        about: result.about == null ? null : Endpoint(result.about!, anchor),
        details: result.details,
        parent: result.place,
      );
    }
    final a = p.createArtifact(
      title: result.title,
      kind: idea == null ? kind : ArtifactKind.document,
      parent: result.place,
      type: idea == null ? type : ProjectSchema.idea,
      status: idea,
      body: result.details.isEmpty ? '' : '${result.details}\n',
      kanbanTemplate: result.template,
      template: result.docTemplate,
      // Blank chosen: not even the type's default template.
      blank: result.docTemplate == null,
    );
    if (result.about != null) p.link(Endpoint(a.id), Endpoint(result.about!, anchor));
    return a;
  });
  if (created == null) return null;
  if (idea == null) {
    ws.open(created.id);
  } else if (context.mounted) {
    showToast(
      context,
      '$noun added: ${created.title}',
      action: 'Open',
      onAction: () => ws.open(created.id),
      duration: const Duration(seconds: 5),
    );
  }
  return created;
}

class _NewArtifact {
  const _NewArtifact(this.title, this.details, this.place, this.about, this.template, this.docTemplate);

  /// The document template to start from, if any.
  final String? docTemplate;
  final String title;
  final String details;
  final String? place;
  final String? about;
  final KanbanTemplate template;
}

const _templates = {
  KanbanTemplate.priority: ('Priorities', 'Now, Next, Later: you place the cards.'),
  KanbanTemplate.questions: (
    'Questions',
    'Open, Leaning, Answered: the questions in the folder it is in, by status.',
  ),
  KanbanTemplate.empty: ('Empty', 'One column to start from.'),
};

class _CreateDialog extends StatefulWidget {
  const _CreateDialog({
    required this.kind,
    required this.idea,
    required this.place,
    required this.about,
    this.details = '',
    this.template,
    this.type,
  });

  /// The type of document made, whose templates are offered.
  final String? type;

  /// The document template chosen to start with.
  final String? template;

  final ArtifactKind kind;
  final String? idea;
  final String? place;
  final String? about;
  final String details;

  @override
  State<_CreateDialog> createState() => _CreateDialogState();
}

class _CreateDialogState extends State<_CreateDialog> {
  final _title = TextEditingController();
  late final _details = TextEditingController(text: widget.details);
  late String? _place = widget.place;
  late String? _about = widget.about;
  bool _choosingAbout = false;
  KanbanTemplate _template = KanbanTemplate.priority;
  late String? _docTemplate = widget.template ?? WorkspaceScope.read(context).project.defaultTemplate(widget.type)?.key;

  bool get _isIdea => widget.idea != null;

  @override
  void dispose() {
    _title.dispose();
    _details.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _title.text.trim();
    if (title.isEmpty) return;
    Navigator.pop(context, _NewArtifact(title, _details.text.trim(), _place, _about, _template, _docTemplate));
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final places = placesIn(ws.project);
    if (!places.any((p) => p.id == _place)) _place = null;
    final about = _about == null ? null : ws.project.artifact(_about!);
    final heading = switch (widget.idea) {
      ProjectSchema.question => 'New question',
      ProjectSchema.parked => 'Park an idea',
      _ when widget.kind == ArtifactKind.kanban => 'New Kanban',
      _ when widget.type != null => 'New ${(ws.project.schema.type(widget.type)?.name ?? widget.type!).toLowerCase()}',
      _ => 'New ${kindLabel(widget.kind).toLowerCase()}',
    };
    final label = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant);
    // The templates to start from: the type's, or all of them grouped by
    // type, the defaults first.
    final types = ws.project.schema.types.keys.toList();
    final offered = [
      for (final t in ws.project.templates)
        if (widget.type == null || t.type == widget.type) t,
    ]..sort((a, b) {
        int rank(DocTemplate t) => t.type == null ? types.length : types.indexOf(t.type!).clamp(0, types.length);
        final byType = rank(a) - rank(b);
        return byType != 0 ? byType : (b.isDefault ? 1 : 0) - (a.isDefault ? 1 : 0);
      });

    return AlertDialog(
      title: Text(heading),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _title,
              autofocus: true,
              decoration: InputDecoration(
                hintText: switch (widget.idea) {
                  ProjectSchema.question => 'What do you want to find out?',
                  ProjectSchema.parked => 'The idea, in a line',
                  _ => 'Title',
                },
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (_isIdea) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _details,
                minLines: 2,
                maxLines: 6,
                decoration: const InputDecoration(hintText: 'Details (optional, markdown)'),
              ),
            ],
            const SizedBox(height: 16),
            Text('In', style: label),
            const SizedBox(height: 4),
            DropdownButtonFormField<String?>(
              initialValue: _place,
              isExpanded: true,
              decoration: const InputDecoration(isDense: true),
              items: [
                for (final place in places)
                  DropdownMenuItem(
                    value: place.id,
                    child: Padding(
                      padding: EdgeInsets.only(left: place.depth * 16.0),
                      child: Row(
                        children: [
                          Icon(place.icon, size: 16, color: scheme.onSurfaceVariant),
                          const SizedBox(width: 8),
                          Flexible(child: Text(place.label, overflow: TextOverflow.ellipsis)),
                        ],
                      ),
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _place = v),
            ),
            if (widget.kind == ArtifactKind.document && !_isIdea && offered.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Template', style: label),
              const SizedBox(height: 4),
              DropdownButtonFormField<String?>(
                initialValue: _docTemplate,
                isExpanded: true,
                decoration: const InputDecoration(isDense: true),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Blank')),
                  for (final t in offered)
                    DropdownMenuItem(
                      value: t.key,
                      child: Row(
                        children: [
                          // Without a type asked for, each template says
                          // which type it makes.
                          if (widget.type == null) ...[
                            Icon(
                              iconNamed(ws.project.schema.type(t.type)?.icon) ?? Icons.description_outlined,
                              size: 16,
                              color: hexColor(ws.project.schema.type(t.type)?.color) ?? scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: Text(
                              [
                                switch (widget.type == null ? ws.project.schema.type(t.type) : null) {
                                  final type? => '${type.name}: ${t.title}',
                                  null => t.title,
                                },
                                if (t.isDefault) 'default',
                                ?t.description,
                              ].join(' · '),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => _docTemplate = v),
              ),
            ],
            if (widget.kind == ArtifactKind.kanban && !_isIdea) ...[
              const SizedBox(height: 16),
              Text('Start from', style: label),
              const SizedBox(height: 4),
              RadioGroup<KanbanTemplate>(
                groupValue: _template,
                onChanged: (v) => setState(() => _template = v ?? _template),
                child: Column(
                  children: [
                    for (final MapEntry(key: t, value: (name, about)) in _templates.entries)
                      RadioListTile<KanbanTemplate>(
                        value: t,
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(name),
                        subtitle: Text(about),
                      ),
                  ],
                ),
              ),
            ],
            if (_isIdea) ...[
              const SizedBox(height: 16),
              Text(widget.idea == ProjectSchema.question ? 'About' : 'Related to', style: label),
              const SizedBox(height: 4),
              if (about != null)
                Row(
                  children: [
                    artifactIcon(context, about),
                    const SizedBox(width: 8),
                    Expanded(child: Text(about.title, overflow: TextOverflow.ellipsis)),
                    TextButton(
                      onPressed: () => setState(() => _about = null),
                      child: const Text('Remove'),
                    ),
                  ],
                )
              else if (_choosingAbout)
                ArtifactSearch(
                  hint: 'Find what it is about…',
                  maxHeight: 220,
                  onPick: (hit) => setState(() {
                    _about = hit.artifact.id;
                    _choosingAbout = false;
                  }),
                )
              else
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _choosingAbout = true),
                    icon: const Icon(Icons.add_link_rounded, size: 16),
                    label: const Text('Link to a document (optional)'),
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Create')),
      ],
    );
  }
}

/// Asks where to move [artifact]: the top level or any folder (not inside
/// itself). Returns false when cancelled, otherwise moves it.
Future<void> moveToFolderFlow(BuildContext context, Artifact artifact) async {
  final ws = WorkspaceScope.read(context);
  final excluded = {artifact.id, for (final d in ws.project.descendants(artifact.id)) d.id};
  final places = placesIn(ws.project).where((p) => !excluded.contains(p.id)).toList();
  final scheme = Theme.of(context).colorScheme;
  final chosen = await showDialog<Place>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text('Move “${artifact.title}” to…'),
      children: [
        for (final place in places)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, place),
            child: Padding(
              padding: EdgeInsets.only(left: place.depth * 16.0),
              child: Row(
                children: [
                  Icon(place.icon, size: 17, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      place.label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: place.id == artifact.parent ? FontWeight.w600 : null),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
  if (chosen == null || chosen.id == artifact.parent) return;
  ws.mutate(label: 'Move', (p) => p.moveArtifact(artifact.id, parent: chosen.id));
  if (chosen.id != null) ws.reveal(artifact.id);
}

/// Picks a tag to add, offering the project's tags (with their colours)
/// as you type. Returns the normalised tag, or null.
Future<String?> pickTag(BuildContext context, {Set<String> exclude = const {}}) {
  final ws = WorkspaceScope.read(context);
  return showDialog<String>(
    context: context,
    builder: (_) => WorkspaceScope(workspace: ws, child: _TagPicker(exclude: exclude)),
  );
}

class _TagPicker extends StatefulWidget {
  const _TagPicker({required this.exclude});
  final Set<String> exclude;

  @override
  State<_TagPicker> createState() => _TagPickerState();
}

/// A search field over the tags it narrows down: statuses apart, the
/// project's tags by use, and a new tag when nothing matches exactly.
/// Up and down move the highlight, Enter takes it.
class _TagPickerState extends State<_TagPicker> {
  final _controller = TextEditingController();
  int _highlight = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit(String raw) {
    final tag = Project.normalizeTag(raw);
    if (tag.isNotEmpty) Navigator.pop(context, tag);
  }

  /// What the typed text offers, from the text as it is now.
  ({List<(TagGroup?, List<String>)> topics, String? create, List<String> order}) _options(Project project) {
    final query = Project.normalizeTag(_controller.text);
    bool fits(String t) => !widget.exclude.contains(t) && t.toLowerCase().contains(query.toLowerCase());
    final found = project.tagCounts().keys.where(fits).toList();
    final exact = found.any((t) => t.toLowerCase() == query.toLowerCase());
    final create = query.isNotEmpty && !exact && !widget.exclude.contains(query) ? query : null;
    // Under their groups' headings, in that order, as the Tags tab lists them.
    final topics = project.tagSections(found);
    return (topics: topics, create: create, order: [for (final (_, tags) in topics) ...tags, ?create]);
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final (:topics, :create, :order) = _options(ws.project);
    final highlight = order.isEmpty ? -1 : _highlight.clamp(0, order.length - 1);

    Widget chip(String t, {bool isNew = false}) {
      final on = order.indexOf(t) == highlight;
      return Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: on ? scheme.primary : Colors.transparent, width: 1.5),
        ),
        child: TagChip(
          tag: isNew ? 'new: $t' : t,
          color: isNew ? scheme.outline : tagColor(ws.project, t),
          onTap: () => _submit(t),
        ),
      );
    }

    Widget section(String title, List<Widget> chips) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(fontSize: 11, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 2, runSpacing: 2, children: chips),
        ],
      ),
    );

    return Dialog(
      alignment: const Alignment(0, -0.6),
      child: SizedBox(
        width: 520,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowDown): () => setState(() => _highlight = highlight + 1),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () => setState(() => _highlight = (highlight - 1).clamp(0, 1 << 20)),
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _controller,
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'Find a tag, or type a new one',
                    prefixIcon: Icon(Icons.sell_outlined, size: 17),
                  ),
                  onChanged: (_) => setState(() => _highlight = 0),
                  onSubmitted: (text) {
                    final now = _options(ws.project).order;
                    now.isEmpty ? _submit(text) : _submit(now[_highlight.clamp(0, now.length - 1)]);
                  },
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (group, tags) in topics)
                          section(
                            group?.name.toUpperCase() ?? (topics.length > 1 ? 'OTHER TAGS' : 'TAGS'),
                            [for (final t in tags) chip(t)],
                          ),
                        if (create != null) section('NEW', [chip(create, isNew: true)]),
                        if (order.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 14),
                            child: Text('Already tagged.', style: TextStyle(color: scheme.onSurfaceVariant)),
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
    );
  }
}

Future<void> importFlow(BuildContext context) async {
  final ws = WorkspaceScope.read(context);
  final files = await openFiles(
    acceptedTypeGroups: const [
      XTypeGroup(label: 'All supported', extensions: [
        'md', 'markdown', 'txt', 'png', 'jpg', 'jpeg', 'gif', 'webp', 'svg',
        'pdf', 'mp4', 'webm', 'mov', 'mkv', 'mp3', 'wav', 'ogg', 'flac', 'm4a',
        'mmd', 'mermaid',
      ]),
      XTypeGroup(label: 'Any file'),
    ],
  );
  if (files.isEmpty || !context.mounted) return;
  final markdown = files.where((f) => const {'.md', '.markdown'}.contains(p.extension(f.path).toLowerCase())).toList();
  final places = placesIn(ws.project);
  String? folder = defaultPlace(ws.project, ws.current);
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
              DropdownButtonFormField<String?>(
                initialValue: folder,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'In', isDense: true),
                items: [
                  for (final place in places)
                    DropdownMenuItem(
                      value: place.id,
                      child: Padding(
                        padding: EdgeInsets.only(left: place.depth * 16.0),
                        child: Row(
                          children: [
                            Icon(place.icon, size: 16),
                            const SizedBox(width: 8),
                            Flexible(child: Text(place.label, overflow: TextOverflow.ellipsis)),
                          ],
                        ),
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => folder = v),
              ),
              if (markdown.isNotEmpty)
                CheckboxListTile(
                  value: split,
                  dense: true,
                  onChanged: (v) => setState(() => split = v ?? true),
                  title: const Text('Split markdown by headings'),
                  subtitle: const Text('Each file becomes a folder; ## and ### sections become their own documents'),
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

  final parent = folder;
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

/// Asks for a Mermaid flowchart (prefilled with [source]) and a title, then
/// makes a whiteboard drawing it, in [parent] (default: where you are),
/// and opens it. Returns the board's id.
Future<String?> mermaidFlow(BuildContext context, {String? source, String? title, String? parent}) async {
  final ws = WorkspaceScope.read(context);
  final result = await showDialog<(String, String)>(
    context: context,
    builder: (_) => _MermaidDialog(source: source, title: title),
  );
  if (result == null || !context.mounted) return null;
  final (text, name) = result;
  final made = ws.mutate(
    label: 'New whiteboard from Mermaid',
    (p) => p.importMermaid(text, title: name, parent: parent ?? defaultPlace(p, ws.current)),
  );
  if (made == null) return null;
  ws.open(made.board.id);
  if (made.skipped.isNotEmpty && context.mounted) {
    showToast(context, 'Left out ${made.skipped.length} line${made.skipped.length == 1 ? '' : 's'} not understood: ${made.skipped.first}');
  }
  return made.board.id;
}

class _MermaidDialog extends StatefulWidget {
  const _MermaidDialog({this.source, this.title});
  final String? source;
  final String? title;

  @override
  State<_MermaidDialog> createState() => _MermaidDialogState();
}

class _MermaidDialogState extends State<_MermaidDialog> {
  late final _source = TextEditingController(
    text: widget.source ?? 'flowchart TD\n  A[Start] --> B{Choice?}\n  B -->|yes| C[Do it]\n  B -->|no| D[Park it]\n',
  );
  late final _title = TextEditingController(text: widget.title);

  @override
  void initState() {
    super.initState();
    _source.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _source.dispose();
    _title.dispose();
    super.dispose();
  }

  /// What the source draws, or why it can't be read.
  (String, bool) _summary() {
    try {
      final c = MermaidChart.parse(_source.text);
      final links = c.edges.where((e) => !e.hidden).length;
      return (
        [
          '${c.nodes.length} shape${c.nodes.length == 1 ? '' : 's'}',
          '$links line${links == 1 ? '' : 's'}',
          if (c.subgraphs.isNotEmpty) '${c.subgraphs.length} frame${c.subgraphs.length == 1 ? '' : 's'}',
        ].join(', ') +
            (c.skipped.isEmpty ? '' : ' · not understood: ${c.skipped.join(' · ')}'),
        c.nodes.isNotEmpty,
      );
    } on FormatException catch (e) {
      return (e.message, false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (summary, ok) = _summary();
    final chartTitle = ok ? MermaidChart.parse(_source.text).title : null;
    return AlertDialog(
      title: const Text('Whiteboard from Mermaid'),
      content: SizedBox(
        width: 620,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _title,
              decoration: InputDecoration(labelText: 'Title', hintText: chartTitle ?? 'Flowchart', isDense: true),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _source,
              autofocus: true,
              minLines: 12,
              maxLines: 20,
              style: const TextStyle(fontFamily: monoFont, fontSize: 13, height: 1.4),
              decoration: const InputDecoration(
                labelText: 'Flowchart',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              summary,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: ok ? scheme.onSurfaceVariant : scheme.error),
            ),
            const SizedBox(height: 4),
            Text(
              'Shapes and lines are laid out along its direction; subgraphs become frames. '
              "The whiteboard's notes keep this source.",
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: ok ? () => Navigator.pop(context, (_source.text, _title.text.trim())) : null,
          child: const Text('Draw it'),
        ),
      ],
    );
  }
}
