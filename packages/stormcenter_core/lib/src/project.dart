import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'board.dart';
import 'card_size.dart';
import 'schema.dart';
import 'template.dart';
import 'frontmatter.dart';
import 'ids.dart';
import 'journal.dart';
import 'kanban.dart';
import 'kanban_views.dart';
import 'markdown.dart';
import 'mermaid.dart';
import 'model.dart';

class ProjectException implements Exception {
  ProjectException(this.message);
  final String message;
  @override
  String toString() => message;
}

class Problem {
  Problem(this.path, this.message);
  final String path;
  final String message;
  @override
  String toString() => '$path: $message';
}

/// Ids that changed on disk since the previous [Project.refresh].
class ChangeSet {
  final artifacts = <String>{};
  final relations = <String>{};
  final threads = <String>{};

  /// Whether the tag colours ([Project.tagsFile]) changed.
  bool tags = false;

  /// Whether the types and fields (the templates) changed.
  bool schema = false;

  /// Whether a template ([Project.templatesDir]) changed.
  bool templates = false;

  bool get isEmpty =>
      artifacts.isEmpty && relations.isEmpty && threads.isEmpty && !tags && !schema && !templates;
}

/// A search as typed (see [Project.parseQuery]): the words to find, and
/// filters as `(key, value)`: `tags`, `type`, `status` or a field's key.
/// A test on a property in a search, beyond carrying one value: `in`, any
/// of [values] (`priority:P1,P2`); `>`, `>=`, `<`, `<=` against one value
/// (`estimate:>3`, `due:<2027-01-01`, `created:>=2026-06-01`); `any`, any
/// value at all (`priority:any`, or `-priority:none`). [not] turns it round.
typedef FieldTest = ({String key, String op, List<String> values, bool not});

class SearchQuery {
  const SearchQuery(
    this.words, {
    this.kind,
    this.filters = const [],
    this.phrases = const [],
    this.title = const [],
    this.exclude = const [],
    this.excludeFilters = const [],
    this.folder,
    this.missing = const [],
    this.tests = const [],
    this.anyOf = const [],
    this.noneOf = const [],
  });

  /// Words found anywhere: title, body or tags.
  final String words;
  final ArtifactKind? kind;

  /// `(key, value)`: a tag (key `tags`), type, status or field value.
  final List<(String, String)> filters;

  /// Lowercase phrases, found as typed.
  final List<String> phrases;

  /// Lowercase words of the title.
  final List<String> title;

  /// Lowercase words and phrases that must not appear.
  final List<String> exclude;
  final List<(String, String)> excludeFilters;

  /// A folder's id or title: only what it holds, at any depth.
  final String? folder;

  /// Fields (or type, status, tags) that must be empty.
  final List<String> missing;

  /// Tests beyond one value: any of several, a comparison, any value.
  final List<FieldTest> tests;

  /// Alternatives (`a OR b`): of each list, at least one query must match.
  final List<List<SearchQuery>> anyOf;

  /// Groups that must not match (`-(a b)`).
  final List<SearchQuery> noneOf;

  /// Nothing to match in the text: only filters.
  bool get filtersOnly =>
      words.trim().isEmpty &&
      phrases.isEmpty &&
      title.isEmpty &&
      anyOf.every((g) => g.every((q) => q.filtersOnly));

  /// This query with more conditions: [kind] and [folder] when given,
  /// [filters] added; the rest kept.
  SearchQuery refine({ArtifactKind? kind, Iterable<(String, String)> filters = const [], String? folder}) =>
      SearchQuery(
        words,
        kind: kind ?? this.kind,
        filters: [...this.filters, ...filters],
        phrases: phrases,
        title: title,
        exclude: exclude,
        excludeFilters: excludeFilters,
        folder: folder ?? this.folder,
        missing: missing,
        tests: tests,
        anyOf: anyOf,
        noneOf: noneOf,
      );
}

/// One deletion in the trash (see [Project.listTrash]).
class TrashEntry {
  const TrashEntry({
    required this.name,
    required this.id,
    required this.title,
    required this.kind,
    required this.deleted,
    required this.count,
  });

  /// Its folder in the trash.
  final String name;

  /// What was deleted (and with it [count] - 1 artifacts it held).
  final String id;
  final String title;
  final ArtifactKind kind;

  /// When, as an ISO time.
  final String deleted;
  final int count;
}

class SearchHit {
  SearchHit(this.artifact, this.score, this.snippet, this.anchor);
  final Artifact artifact;
  final int score;
  final String? snippet;
  final String? anchor;
}

class Backlink {
  Backlink(this.source, this.link);
  final Artifact source;
  final Link link;
}

/// A Stormcenter project folder. See docs/DESIGN.md for the format.
///
/// All IO is synchronous: files are small, and it keeps every operation
/// atomic with respect to the in-memory index. Call [refresh] before
/// operating when another process (the app or an agent) may have written.
class Project {
  Project._(String root, String name)
    : this._withJournal(
        root,
        name,
        Journal(p.join(root, stateDir, 'undo')),
      );

  Project._withJournal(this.root, this.name, this._journal)
    : _items = _Store(
        p.join(root, 'items'),
        '.md',
        parseArtifact,
        (a) => a.id,
        _journal,
      ),
      _relations = _Store(
        p.join(root, 'relations'),
        '.json',
        (t) => Relation.fromJson((jsonDecode(t) as Map).cast()),
        (r) => r.id,
        _journal,
      ),
      _threads = _Store(
        p.join(root, 'comments'),
        '.json',
        (t) => CommentThread.fromJson((jsonDecode(t) as Map).cast()),
        (t) => t.id,
        _journal,
      );

  static const formatVersion = 1;
  static const manifest = 'project.yaml';

  /// The project's private folder: trash, agent history, MCP config.
  static const stateDir = '.stormcenter';

  /// Its name from before the app was renamed (Brainstorm → Stormcenter).
  static const legacyStateDir = '.brainstorm';

  final String root;
  String name;
  final Journal _journal;
  final _Store<Artifact> _items;
  final _Store<Relation> _relations;
  final _Store<CommentThread> _threads;
  final problems = <Problem>[];

  // ----------------------------------------------------------------- undo

  /// Runs [op] as one undoable step named [label]. Nested transactions
  /// join the outer one.
  T transaction<T>(String label, T Function() op) {
    _journal.begin(label);
    try {
      return op();
    } finally {
      _journal.end();
    }
  }

  String? get undoLabel => _journal.undoLabel;
  String? get redoLabel => _journal.redoLabel;

  /// Reverts the last transaction made through this instance and reloads.
  /// Returns its label, or null when there is nothing to undo.
  /// Position in the undo journal, for [recordSince].
  int get undoMark => _journal.mark;

  /// Contents of the small data files (items, relations, comments,
  /// boards, tag colours), to diff against later with [recordSince].
  Map<String, Uint8List> snapshot() => {
    for (final folder in ['items', 'relations', 'comments', 'boards', templatesDir])
      if (Directory(p.join(root, folder)).existsSync())
        for (final f in Directory(
          p.join(root, folder),
        ).listSync().whereType<File>())
          if (!p.basename(f.path).contains('.tmp-'))
            f.path: f.readAsBytesSync(),
    for (final name in [tagsFile, fieldsFile])
      if (File(p.join(root, name)).existsSync()) p.join(root, name): File(p.join(root, name)).readAsBytesSync(),
  };

  /// Records everything that changed since [before] (typically another
  /// process's work, such as an agent run) as one undoable step. Returns
  /// the number of files that changed.
  ///
  /// Paths that recorded steps touched since [mark] (taken with
  /// [undoMark] when [before] was) are left out, so undoing the step never
  /// reverts the user's own edits or another run's.
  int recordSince(String label, Map<String, Uint8List> before, {int? mark}) {
    final now = snapshot();
    final step = UndoStep(label);
    final skip = mark == null ? const <String>{} : _journal.touchedSince(mark);
    for (final entry in before.entries) {
      final current = now[entry.key];
      if (skip.contains(entry.key)) continue;
      if (current == null || !_sameBytes(current, entry.value)) {
        step.changes[entry.key] = entry.value;
      }
    }
    for (final path in now.keys) {
      if (!before.containsKey(path) && !skip.contains(path)) {
        step.changes[path] = null;
      }
    }
    _journal.push(step);
    return step.changes.length;
  }

  static bool _sameBytes(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  String? undo() => _restore(_journal.undo);

  String? redo() => _restore(_journal.redo);

  String? _restore(String? Function() apply) {
    try {
      final label = apply();
      if (label != null) refresh();
      return label;
    } on JournalConflict catch (e) {
      throw ProjectException(
        'Cannot undo "${e.label}": ${p.relative(e.path, from: root)} was changed '
        'since (by Claude or another window). Undo history was cleared.',
      );
    }
  }

  static bool isProject(String root) =>
      File(p.join(root, manifest)).existsSync();

  static Project create(String root, {required String name}) {
    if (isProject(root)) throw ProjectException('$root is already a project');
    final dir = Directory(root)..createSync(recursive: true);
    for (final sub in ['items', 'files', 'boards', 'relations', 'comments']) {
      Directory(p.join(dir.path, sub)).createSync();
    }
    _atomicWrite(
      p.join(root, manifest),
      'name: ${jsonEncode(name)}\nformat: $formatVersion\n',
    );
    _atomicWrite(p.join(root, stateDir, '.gitignore'), '*\n');
    return open(root);
  }

  static Project open(String root) {
    final file = File(p.join(root, manifest));
    if (!file.existsSync()) {
      throw ProjectException(
        '$root is not a Stormcenter project (no $manifest)',
      );
    }
    final yaml = loadYaml(file.readAsStringSync());
    final name = yaml is Map ? yaml['name']?.toString() : null;
    _migrateStateDir(root);
    _keepLineEndings(root);
    return Project._(p.normalize(p.absolute(root)), name ?? p.basename(root))
      ..refresh();
  }

  /// `.gitattributes` of a project: git keeps its files as written. With
  /// autocrlf (Windows' default), git would otherwise rewrite their line
  /// endings on checkout.
  static const gitAttributes = '.gitattributes';

  /// Writes [gitAttributes] into a project that has none. Best effort.
  static void _keepLineEndings(String root) {
    final file = File(p.join(root, gitAttributes));
    if (file.existsSync()) return;
    try {
      _atomicWrite(file.path, '# Stormcenter writes these files itself: git keeps them as they are.\n* -text\n');
    } on FileSystemException {
      // A read-only folder: the project works without it.
    }
  }

  /// Renames a project's [legacyStateDir] to [stateDir], keeping its trash
  /// and agent history. Best effort: if another process holds a file in it
  /// open (Windows refuses the rename then), the project works without them
  /// and the next open tries again.
  static void _migrateStateDir(String root) {
    final legacy = Directory(p.join(root, legacyStateDir));
    if (!legacy.existsSync() || Directory(p.join(root, stateDir)).existsSync()) return;
    try {
      legacy.renameSync(p.join(root, stateDir));
    } on FileSystemException {
      // Leave it for the next open.
    }
  }

  // ---------------------------------------------------------------- reading

  ChangeSet refresh() {
    problems.clear();
    final templates = _refreshTemplates();
    final changes = ChangeSet()
      ..artifacts.addAll(_items.refresh(problems))
      ..relations.addAll(_relations.refresh(problems))
      ..threads.addAll(_threads.refresh(problems))
      ..tags = _refreshTags()
      ..templates = templates;
    // Documents' fields of their own are in the schema too.
    final before = _fieldsStamp;
    if (templates || changes.artifacts.isNotEmpty) _rebuildSchema();
    return changes..schema = templates || _fieldsStamp != before;
  }

  // ------------------------------------------------------------- templates

  /// Templates: the kinds of document, one `<key>.md` each (see
  /// [DocTemplate]). A document's `type` names its template.
  static const templatesDir = 'templates';

  /// Where an older project kept its types and fields; it is converted to
  /// templates when the project is opened (see [_convertToTemplates]).
  static const fieldsFile = 'fields.json';

  ProjectSchema _schema = const ProjectSchema();
  Map<String, DocTemplate> _templates = {};
  String _templatesStamp = '';

  /// The templates as types and fields (see [ProjectSchema]), with the
  /// documents' fields of their own.
  ProjectSchema get schema => _schema;

  String _fieldsStamp = '';

  void _rebuildSchema() {
    _schema = ProjectSchema.fromTemplates(
      _templates.values.where((t) => t.legacy == null),
      docs: artifacts.where((a) => a.ownFields.isNotEmpty),
    );
    _fieldsStamp = jsonEncode({for (final f in _schema.fields.values) f.key: f.toJson()});
  }

  /// [f] as a field of [a]'s own (or of a new document of [type]), checked:
  /// a key of its own, not one its template has; values for a choice; the
  /// kind the same key has elsewhere (the same key is one field). Without
  /// rules: those are a template's.
  FieldDef _ownField(Artifact? a, String? type, FieldDef f) {
    if (!_key.hasMatch(f.key) || ProjectSchema.reserved.contains(f.key)) {
      throw ProjectException('"${f.key}" can\'t be a field: use lowercase words joined by -, not ${ProjectSchema.reserved.join(', ')}');
    }
    if (_schema.perType[type]?[f.key] case final t?) {
      throw ProjectException('Its template already has ${t.name}: set its value instead');
    }
    if (f.isChoice && f.options.isEmpty && !f.open) throw ProjectException('${f.name} needs values, or to accept others');
    if ({for (final o in f.options) o.value}.length != f.options.length) throw ProjectException('Two values of ${f.name} are the same');
    final elsewhere = <(FieldKind, String)>[
      for (final t in _templates.values.where((t) => t.legacy == null))
        for (final x in t.fields)
          if (x.key == f.key) (x.kind, 'template ${t.title}'),
      for (final o in artifacts)
        if (o.id != a?.id)
          for (final x in o.ownFields)
            if (x.key == f.key) (x.kind, '"${o.title}"'),
    ];
    for (final (kind, where) in elsewhere) {
      if (kind == f.kind) continue;
      throw ProjectException(
        '"${f.key}" is a ${kind.name} field in $where: the same key is the same field everywhere, so it is a ${kind.name} here too (or give it another key)',
      );
    }
    return f.bare;
  }

  /// The templates, by name.
  List<DocTemplate> get templates => _templates.values.toList()..sort((a, b) => a.title.compareTo(b.title));

  DocTemplate? template(String? key) => key == null ? null : _templates[key];

  DocTemplate requireTemplate(String key) =>
      _templates[key] ??
      (throw ProjectException(
        'No template "$key"${_templates.isEmpty ? '' : '. Templates: ${_templates.keys.join(', ')}'}',
      ));

  bool _refreshTemplates() {
    final dir = Directory(p.join(root, templatesDir));
    var changed = _readTemplates();
    // An older project: types and fields in fields.json, templates of a
    // type. A project without templates at all gets the built-in ones.
    if (File(p.join(root, fieldsFile)).existsSync() || !dir.existsSync() || _templates.values.any((t) => t.legacy != null)) {
      _convertToTemplates();
      _readTemplates();
      changed = true;
    }
    return changed;
  }

  bool _readTemplates() {
    final dir = Directory(p.join(root, templatesDir));
    final files = dir.existsSync()
        ? (dir.listSync().whereType<File>().where((f) => f.path.endsWith('.md') && !p.basename(f.path).contains('.tmp-')).toList()
            ..sort((a, b) => a.path.compareTo(b.path)))
        : <File>[];
    final stamp = [for (final f in files) '${p.basename(f.path)}@${f.lastModifiedSync().microsecondsSinceEpoch}'].join('|');
    if (stamp == _templatesStamp) return false;
    _templatesStamp = stamp;
    final next = <String, DocTemplate>{};
    for (final f in files) {
      final key = p.basenameWithoutExtension(f.path);
      try {
        next[key] = DocTemplate.parse(key, f.readAsStringSync());
      } on Exception catch (e) {
        problems.add(Problem(f.path, 'Unreadable template: $e'));
      }
    }
    _templates = next;
    _rebuildSchema();
    return true;
  }

  /// Rewrites an older project's types, fields and templates as templates,
  /// keeping the old files in `.stormcenter/before-templates-<time>/`:
  /// - each type becomes the template of its key, with the fields that
  ///   applied to it; its statuses are its status field, its moves a rule,
  ///   as are each field's moves, range and the statuses that needed it;
  ///   a template of the same key as its type adds its text, tags, values;
  /// - each other template becomes a template of its own, a copy of its
  ///   type's statuses and fields with its own text, tags and values.
  /// Documents keep their type (now their template), status and values.
  void _convertToTemplates() {
    final file = File(p.join(root, fieldsFile));
    var old = ProjectSchema.fromJson(null);
    if (file.existsSync()) {
      try {
        old = ProjectSchema.fromJson((jsonDecode(file.readAsStringSync()) as Map).cast());
      } catch (e) {
        problems.add(Problem(file.path, 'Unreadable types and fields, left as they were: $e'));
        return;
      }
    }
    final legacy = {for (final t in _templates.values) if (t.legacy != null) t.key: t};
    final kept = {for (final t in _templates.values) if (t.legacy == null) t.key: t};

    FieldDef bare(FieldDef f) => FieldDef(
      key: f.key,
      kind: f.kind,
      label: f.label,
      description: f.description,
      options: f.options,
      open: f.open,
      onCards: f.onCards,
    );
    List<FieldRule> rulesOf(FieldDef f, TypeDef? type) => [
      if (f.transitions != null) FieldRule(kind: RuleKind.moves, field: f.key, moves: f.transitions!),
      if (f.min != null || f.max != null || f.whole) FieldRule(kind: RuleKind.range, field: f.key, min: f.min, max: f.max, whole: f.whole),
      if (type != null && f.requiredIn.any((s) => type.status(s) != null))
        FieldRule(kind: RuleKind.needed, field: f.key, when: [for (final s in f.requiredIn) if (type.status(s) != null) s]),
    ];
    final out = <String, DocTemplate>{};
    final merged = <String>{};
    for (final type in old.types.values) {
      if (kept.containsKey(type.key)) continue;
      final fields = [for (final f in old.fields.values) if (f.appliesTo(type.key)) f];
      final same = legacy[type.key];
      final ownText = same != null && (same.legacy!.type == type.key || same.legacy!.type == null);
      if (ownText) merged.add(type.key);
      final description = [
        ?type.description,
        if (ownText && same.description != null && same.description != type.description) same.description!,
      ].join(' ');
      out[type.key] = DocTemplate.ofType(
        type,
        name: ownText ? same.name ?? type.label : null,
        description: description.isEmpty ? null : description,
        fields: [for (final f in fields) bare(f)],
        rules: [for (final f in fields) ...rulesOf(f, type)],
        values: ownText ? {if (same.legacy!.status != null) DocTemplate.status: same.legacy!.status, ...same.legacy!.values} : const {},
        tags: ownText ? same.tags : const [],
        body: ownText ? same.body : '',
      );
    }
    for (final t in legacy.values) {
      if (merged.contains(t.key)) continue;
      var key = t.key;
      for (var i = 2; out.containsKey(key) || kept.containsKey(key); i++) {
        key = '${t.key}-$i';
      }
      final type = old.type(t.legacy!.type);
      final fields = [for (final f in old.fields.values) if (type == null ? f.types.isEmpty : f.appliesTo(type.key)) f];
      final values = {if (t.legacy!.status != null) DocTemplate.status: t.legacy!.status, ...t.legacy!.values};
      out[key] = type == null
          ? DocTemplate(
              key: key,
              name: t.name ?? t.title,
              description: t.description,
              fields: [for (final f in fields) bare(f)],
              rules: [for (final f in fields) ...rulesOf(f, null)],
              values: values,
              tags: t.tags,
              body: t.body,
            )
          : DocTemplate.ofType(
              type,
              key: key,
              name: t.name ?? t.title,
              description: t.description,
              fields: [for (final f in fields) bare(f)],
              rules: [for (final f in fields) ...rulesOf(f, type)],
              values: values,
              tags: t.tags,
              body: t.body,
            );
    }
    // The old files, kept aside, then the new ones.
    final dir = Directory(p.join(root, templatesDir));
    final backup = p.join(root, stateDir, 'before-templates-${DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[:.]'), '-')}');
    if (file.existsSync() || legacy.isNotEmpty) {
      Directory(p.join(backup, templatesDir)).createSync(recursive: true);
      if (file.existsSync()) _atomicWrite(p.join(backup, fieldsFile), file.readAsStringSync());
      for (final k in legacy.keys) {
        _atomicWrite(p.join(backup, templatesDir, '$k.md'), File(_templatePath(k)).readAsStringSync());
      }
    }
    dir.createSync(recursive: true);
    for (final k in legacy.keys) {
      if (!out.containsKey(k)) File(_templatePath(k)).deleteSync();
    }
    for (final t in out.values) {
      _atomicWrite(_templatePath(t.key), t.serialize());
    }
    if (file.existsSync()) file.deleteSync();
  }

  String _templatePath(String key) => p.join(root, templatesDir, '$key.md');

  void _writeTemplate(DocTemplate t) {
    Directory(p.join(root, templatesDir)).createSync(recursive: true);
    _journalled(_templatePath(t.key), t.serialize());
    _templates[t.key] = t;
    _templatesStamp = '';
    _rebuildSchema();
  }

  static final _key = RegExp(r'^[a-z][a-z0-9-]*$');

  /// Adds or replaces template [t], checking it whole:
  /// - each field: a key of lowercase words, not one the frontmatter uses
  ///   itself (but `status`, a choice); a list needs values or to accept
  ///   others; the same kind as the field of that key in other templates
  ///   (the same key is one field across them);
  /// - each rule: on a field it has, of a kind that suits it (moves on a
  ///   choice, between its values; a range on a number; a needed field in
  ///   statuses it has); one of a kind per field, the last kept;
  /// - its values (where documents start): each suits its field and rules.
  /// Documents keep their values, even those it no longer has a field for.
  DocTemplate defineTemplate(DocTemplate t) {
    if (!_key.hasMatch(t.key)) throw ProjectException('"${t.key}" can\'t name a template: use lowercase words joined by -');
    final seen = <String>{};
    for (final f in t.fields) {
      if (!seen.add(f.key)) throw ProjectException('${t.title} has two fields "${f.key}"');
      if (f.key == DocTemplate.status) {
        if (f.kind != FieldKind.choice) throw ProjectException('The status is a choice of one value');
        if (f.options.isEmpty) throw ProjectException('The status needs values: where a document can stand');
      } else if (!_key.hasMatch(f.key) || ProjectSchema.reserved.contains(f.key)) {
        throw ProjectException('"${f.key}" can\'t be a field: use lowercase words joined by -, not ${ProjectSchema.reserved.where((r) => r != 'status').join(', ')}');
      }
      if (f.isChoice && f.options.isEmpty && !f.open) {
        throw ProjectException('${f.name} needs values, or to accept others');
      }
      if ({for (final o in f.options) o.value}.length != f.options.length) throw ProjectException('Two values of ${f.name} are the same');
      final other = _schema.fields[f.key];
      if (other != null && other.kind != f.kind && other.types.any((k) => k != t.key)) {
        throw ProjectException(
          '"${f.key}" is a ${other.kind.name} field in ${other.types.where((k) => k != t.key).join(', ')}: the same key is the same field in every template, so it is a ${other.kind.name} here too (or give it another key)',
        );
      }
    }
    // A required field starts with a value: documents get it, and it is
    // never empty after.
    for (final f in t.fields) {
      if (f.required && f.key != DocTemplate.status && _blank(t.values[f.key])) {
        throw ProjectException('${f.name} is required, so it needs a starting value (values)');
      }
    }
    final rules = <String, FieldRule>{};
    for (final r in t.rules) {
      final f = t.field(r.field);
      if (f == null) throw ProjectException('A rule names field "${r.field}", which ${t.title} doesn\'t have');
      switch (r.kind) {
        case RuleKind.moves:
          if (f.kind != FieldKind.choice) throw ProjectException('Only a choice of one value (like the status) has moves between its values');
          for (final m in r.moves) {
            final strays = [m.to, ...m.from].where((v) => f.option(v) == null);
            if (strays.isNotEmpty) {
              throw ProjectException('${f.name} has no value ${strays.map((v) => '"$v"').join(', ')}: ${f.options.map((o) => o.value).join(', ')}');
            }
          }
        case RuleKind.range:
          if (f.kind != FieldKind.number) throw ProjectException('Only a number field has a range');
          if (r.min != null && r.max != null && r.min! > r.max!) {
            throw ProjectException('${f.name}: the lowest value (${r.min}) is above the highest (${r.max})');
          }
        case RuleKind.needed:
          final status = t.statusField;
          if (status == null) throw ProjectException('${t.title} has no status, so no status a field is needed in');
          final strays = r.when.where((v) => status.option(v) == null);
          if (strays.isNotEmpty) {
            throw ProjectException('${t.title} has no status ${strays.map((v) => '"$v"').join(', ')}: ${status.options.map((o) => o.value).join(', ')}');
          }
          if (r.values.isNotEmpty) {
            if (!f.isChoice && f.kind != FieldKind.checkbox) {
              throw ProjectException('Only a choice or a checkbox can be needed at given values; ${f.name} is ${f.kind.name}');
            }
            final wrong = f.kind == FieldKind.checkbox
                ? r.values.where((v) => v != 'true' && v != 'false')
                : f.open
                ? const <String>[]
                : r.values.where((v) => f.option(v) == null);
            if (wrong.isNotEmpty) {
              throw ProjectException('${f.name} has no value ${wrong.map((v) => '"$v"').join(', ')}${f.isChoice ? ': ${f.options.map((o) => o.value).join(', ')}' : ''}');
            }
          }
      }
      rules['${r.kind.name} ${r.field}'] = r;
    }
    final clean = DocTemplate(
      key: t.key,
      name: t.name?.trim().isEmpty ?? true ? null : t.name!.trim(),
      description: t.description?.trim().isEmpty ?? true ? null : t.description!.trim(),
      icon: t.icon,
      color: t.color,
      fields: t.fields,
      values: {
        for (final e in t.values.entries)
          if (e.value != null) e.key: e.value,
      },
      rules: rules.values.toList(),
      tags: [
        for (final tag in t.tags.map(normalizeTag).toSet())
          if (tag.isNotEmpty) tag,
      ],
      body: t.body.isEmpty || t.body.endsWith('\n') ? t.body : '${t.body}\n',
    );
    final own = ProjectSchema.fromTemplates([clean]);
    for (final e in clean.values.entries) {
      if (e.key == DocTemplate.status) {
        if (clean.statusField?.option('${e.value}') == null) {
          throw ProjectException('${clean.title} starts in status "${e.value}", which it doesn\'t have');
        }
        continue;
      }
      if (own.check(e.key, e.value, clean.key, exists: (x) => artifact(x) != null) case final why?) {
        throw ProjectException(why);
      }
    }
    _writeTemplate(clean);
    return clean;
  }

  /// Gives template [type]'s key its name, icon, colour and statuses (its
  /// status field, created with the template if need be), where documents
  /// start and the moves between statuses (a rule; none: any move).
  /// Statuses gone leave the rules that named them.
  void defineType(TypeDef type) {
    if (!_key.hasMatch(type.key)) throw ProjectException('A template key is lowercase words joined by -, like "lore-page"');
    final values = {for (final s in type.statuses) s.value};
    if (values.length != type.statuses.length) throw ProjectException('Two statuses of ${type.key} share a value');
    if (type.initial != null && !values.contains(type.initial)) {
      throw ProjectException('Initial status "${type.initial}" is not one of ${values.join(', ')}');
    }
    for (final t in type.transitions ?? const <Transition>[]) {
      final unknown = [t.to, ...t.from].where((v) => !values.contains(v));
      if (unknown.isNotEmpty) throw ProjectException('Transition "${t.label}" names unknown statuses: ${unknown.join(', ')}');
    }
    final was = _templates[type.key] ?? DocTemplate(key: type.key);
    const status = DocTemplate.status;
    final field = type.statuses.isEmpty
        ? null
        : (was.statusField ?? const FieldDef(key: status, kind: FieldKind.choice, label: 'Status')).copyWith(options: type.statuses);
    defineTemplate(
      DocTemplate(
        key: type.key,
        name: type.label ?? was.name,
        description: type.description ?? was.description,
        icon: type.icon ?? was.icon,
        color: type.color ?? was.color,
        fields: [?field, for (final f in was.fields) if (f.key != status) f],
        values: {
          for (final e in was.values.entries) if (e.key != status) e.key: e.value,
          if (type.initial != null) status: type.initial,
        },
        rules: [
          for (final r in was.rules)
            if (r.kind == RuleKind.needed)
              if (field != null && r.when.any(values.contains)) r.copyWith(when: [for (final s in r.when) if (values.contains(s)) s]) else ...[]
            else if (r.field != status)
              r,
          if (field != null && type.transitions != null) FieldRule(kind: RuleKind.moves, field: status, moves: type.transitions!),
        ],
        tags: was.tags,
        body: was.body,
      ),
    );
  }

  /// Puts field [field] in the templates of [FieldDef.types] (every
  /// template when empty), its moves, range and the statuses it is needed
  /// in as their rules, and takes it out of the others. One step.
  void defineField(FieldDef field) {
    if (!_key.hasMatch(field.key) || ProjectSchema.reserved.contains(field.key)) {
      throw ProjectException('"${field.key}" can\'t be a field: use lowercase words joined by -, not ${ProjectSchema.reserved.join(', ')}');
    }
    final unknown = field.types.where((t) => !_templates.containsKey(t));
    if (unknown.isNotEmpty) throw ProjectException('Unknown templates: ${unknown.join(', ')}');
    final targets = field.types.isEmpty ? _templates.keys.toList() : field.types;
    final statuses = {for (final k in targets) ...?_templates[k]!.statusField?.options.map((o) => o.value)};
    final strays = field.requiredIn.where((v) => !statuses.contains(v));
    if (strays.isNotEmpty) {
      throw ProjectException('${field.name} is needed in no status ${strays.map((v) => '"$v"').join(', ')}: ${statuses.join(', ')}');
    }
    final bare = FieldDef(
      key: field.key,
      kind: field.kind,
      label: field.label,
      description: field.description,
      options: field.options,
      open: field.open,
      onCards: field.onCards,
    );
    transaction('Define field ${field.name}', () {
      for (final t in _templates.values.toList()) {
        final has = t.field(field.key) != null;
        if (!targets.contains(t.key)) {
          if (has) _withoutField(t, field.key);
          continue;
        }
        final when = [for (final s in field.requiredIn) if (t.statusField?.option(s) != null) s];
        defineTemplate(
          t.copyWith(
            fields: has ? [for (final f in t.fields) f.key == field.key ? bare : f] : [...t.fields, bare],
            rules: [
              for (final r in t.rules) if (r.field != field.key) r,
              if (field.transitions != null) FieldRule(kind: RuleKind.moves, field: field.key, moves: field.transitions!),
              if (field.min != null || field.max != null || field.whole)
                FieldRule(kind: RuleKind.range, field: field.key, min: field.min, max: field.max, whole: field.whole),
              if (when.isNotEmpty) FieldRule(kind: RuleKind.needed, field: field.key, when: when),
            ],
          ),
        );
      }
    });
  }

  /// Takes field [key] out of every template, with its rules and values.
  /// Documents keep their values, unshown.
  void removeField(String key) => transaction('Remove field $key', () {
    for (final t in _templates.values.toList()) {
      if (t.field(key) != null) _withoutField(t, key);
    }
  });

  void _withoutField(DocTemplate t, String key) => defineTemplate(
    t.copyWith(
      fields: [for (final f in t.fields) if (f.key != key) f],
      rules: [
        for (final r in t.rules)
          if (r.field != key && !(key == DocTemplate.status && r.kind == RuleKind.needed)) r,
      ],
      values: {for (final e in t.values.entries) if (e.key != key) e.key: e.value},
    ),
  );

  /// Gives template [key] the key [to], its documents with it: their
  /// `type` names it.
  DocTemplate renameTemplate(String key, String to) {
    final t = requireTemplate(key);
    if (to == key) return t;
    if (_templates.containsKey(to)) throw ProjectException('There is already a template "$to"');
    final moved = defineTemplate(t.copyWith(key: to));
    removeTemplate(key);
    for (final a in artifacts.where((a) => a.type == key).toList()) {
      a.type = to;
      _saveArtifact(a);
    }
    return moved;
  }

  /// A key for a new template named [name], not yet taken.
  String freshTemplateKey(String name) {
    var base = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
    if (base.isEmpty || !_key.hasMatch(base)) base = 'template';
    var key = base;
    for (var i = 2; _templates.containsKey(key); i++) {
      key = '$base-$i';
    }
    return key;
  }

  /// Removes template [key]. Its documents keep their type, status and
  /// values, shown as of an unknown template.
  void removeTemplate(String key) {
    requireTemplate(key);
    final path = _templatePath(key);
    _journal.remember(path);
    File(path).deleteSync();
    _templates.remove(key);
    _templatesStamp = '';
    _rebuildSchema();
  }

  /// Throws when a document of [type] in [status], with [values], lacks a
  /// field that status needs (a [RuleKind.needed] rule). Only fields in
  /// [only] are looked at when given (those just cleared).
  static bool _blank(Object? v) => v == null || (v is String && v.trim().isEmpty) || (v is List && v.isEmpty);

  void _checkNeeded(String? type, String? status, Map<String, Object?> values, {Iterable<String>? only}) {
    if (type == null || status == null) return;
    bool empty(Object? v) => v == null || (v is String && v.trim().isEmpty) || (v is List && v.isEmpty);
    for (final f in _schema.fieldsFor(type)) {
      if (only != null && !only.contains(f.key)) continue;
      if (!f.requiredIn.contains(status)) continue;
      final def = _schema.type(type);
      final where = 'for ${def?.name.toLowerCase() ?? type} to be ${def?.status(status)?.name.toLowerCase() ?? status}';
      final v = values[f.key];
      if (empty(v)) throw ProjectException('${f.name} needs a value $where');
      if (f.neededValues.isEmpty) continue;
      final held = v is List ? v.map((x) => '$x') : ['$v'];
      if (!held.any(f.neededValues.contains)) {
        throw ProjectException(
          '${f.name} must be ${f.neededValues.map((x) => f.option(x)?.name ?? x).join(' or ')} $where, not ${held.map((x) => f.option(x)?.name ?? x).join(', ')}',
        );
      }
    }
  }

  /// Brings document [id] in line with its template, or with template
  /// [key] when it has none (it then becomes one of it): the template's
  /// tags, the values it leaves unset, and the template's sections it
  /// lacks, appended with the template's text under them. Returns what was
  /// added, as words; nothing added leaves it untouched.
  ({Artifact artifact, List<String> added}) applyTemplate(String id, String key) {
    final a = require(id);
    final t = requireTemplate(key);
    if (a.kind != ArtifactKind.document) throw ProjectException('Templates are for documents');
    if (a.type != null && a.type != t.key) {
      throw ProjectException('"${a.title}" is a ${a.type}, not a ${t.key}: change its type to make it one');
    }
    final values = {
      for (final e in t.values.entries)
        if (e.key != DocTemplate.status && !a.fields.containsKey(e.key)) e.key: e.value,
    };
    // Everything is checked before anything is written.
    for (final e in values.entries) {
      if (_schema.check(e.key, e.value, t.key, exists: (x) => artifact(x) != null) case final why?) {
        throw ProjectException(why);
      }
    }
    final tags = [for (final tag in t.tags) if (!a.tags.contains(tag)) tag];
    final have = {for (final s in templateSections(a.body)) s.heading.toLowerCase()};
    final missing = [for (final s in templateSections(t.body)) if (!have.contains(s.heading.toLowerCase())) s];
    final added = [
      if (a.type == null) 'type ${t.key}',
      for (final tag in tags) 'tag $tag',
      for (final k in values.keys) 'field ${_schema.fields[k]?.name ?? k}',
      for (final s in missing) 'section "${s.heading}"',
    ];
    if (added.isEmpty) return (artifact: a, added: const []);
    if (a.type == null) {
      final start = t.values[DocTemplate.status];
      setFields(id, type: t.key, status: start is String ? start : null);
    }
    if (values.isNotEmpty) setFields(id, values: values);
    if (tags.isNotEmpty || missing.isNotEmpty) {
      final body = a.body.trimRight();
      updateArtifact(
        id,
        tags: tags.isEmpty ? null : [...a.tags, ...tags],
        body: missing.isEmpty ? null : '${[if (body.isNotEmpty) body, ...missing.map((s) => s.text)].join('\n\n')}\n',
      );
    }
    return (artifact: require(id), added: added);
  }

  /// Sets what [id] is ([type]), where it stands ([status]) and field
  /// [values] (null removes one), checking each against the schema:
  /// - a new type puts the document in [status], or its type's first;
  /// - a status change must be one of the type's transitions (any, for a
  ///   type without), and meet what the transition requires;
  /// - each value must suit its field.
  /// [clearType] makes the document plain again. Returns the artifact.
  Artifact setFields(
    String id, {
    String? type,
    bool clearType = false,
    String? status,
    Map<String, Object?> values = const {},
    Map<String, FieldDef?> ownFields = const {},
  }) {
    final a = require(id);
    final s = _schema;
    final newType = clearType ? null : type ?? a.type;
    final def = s.type(newType);
    if (newType != null && def == null) {
      throw ProjectException('There is no type "$newType". Types: ${s.types.keys.join(', ')}');
    }
    String? newStatus = a.status;
    if (newType != a.type) {
      newStatus = status ?? def?.start;
      if (newStatus != null && def?.status(newStatus) == null) {
        throw ProjectException('${def?.name ?? 'A plain document'} has no status "$newStatus"');
      }
    } else if (status != null && status != a.status) {
      if (def == null) throw ProjectException('"${a.title}" has no type, so no status');
      if (def.status(status) == null) {
        throw ProjectException('${def.name} has no status "$status": ${def.statuses.map((x) => x.value).join(', ')}');
      }
      // Directly, or through statuses between (each move's requirement
      // met): a chain of moves in one go.
      bool met(Transition t) {
        if (t.requires == null) return true;
        try {
          _checkRequirement(a, t.requires!, t);
          return true;
        } on ProjectException {
          return false;
        }
      }

      final path = def.pathTo(a.status, status, allowed: met) ?? def.pathTo(a.status, status);
      if (path == null) {
        final allowed = def.reachableFrom(a.status).map((r) => r.to);
        throw ProjectException(
          '${def.name}: "${a.status}" can\'t become "$status"${allowed.isEmpty ? '' : '; it can become ${allowed.join(', ')}'}',
        );
      }
      // A chain only through an unmet requirement: say which.
      for (final move in path) {
        if (move.requires case final r?) _checkRequirement(a, r, move);
      }
      newStatus = status;
    }
    // Its fields of its own: added, changed, or removed with their value.
    final own = [...a.ownFields];
    final dropped = <String>[];
    for (final e in ownFields.entries) {
      final at = own.indexWhere((f) => f.key == e.key);
      if (e.value == null) {
        if (at < 0) throw ProjectException('"${a.title}" has no field "${e.key}" of its own');
        own.removeAt(at);
        if (s.perType[newType]?[e.key] == null) dropped.add(e.key);
      } else {
        final f = _ownField(a, newType, e.value!);
        at < 0 ? own.add(f) : own[at] = f;
      }
    }
    if (ownFields.isNotEmpty && a.kind != ArtifactKind.document) throw ProjectException('Only documents have fields');
    // A required field is never empty: a new template gives its starting
    // value where the document has none, and it can't be cleared.
    if (template(newType) case final t?) {
      for (final f in t.fields.where((f) => f.required && f.key != DocTemplate.status)) {
        final given = values.containsKey(f.key);
        if (given && _blank(values[f.key])) throw ProjectException('${f.name} is required on ${t.title}: it can change, not be cleared');
        if (!given && _blank(a.fields[f.key]) && t.values[f.key] != null) values = {...values, f.key: t.values[f.key]};
      }
    }
    for (final e in values.entries) {
      if (dropped.contains(e.key) && e.value != null) throw ProjectException('"${e.key}" is removed from "${a.title}"');
      // A value no field of it holds (left from another template) can go.
      if (e.value == null && s.perType[newType]?[e.key] == null && !own.any((f) => f.key == e.key)) continue;
      if (s.check(e.key, e.value, newType, own: own, exists: (x) => artifact(x) != null) case final why?) {
        throw ProjectException(why);
      }
      // A field with moves changes value by them, as a status does (a first
      // value, or none, is always allowed).
      final field = s.fieldOf(newType, e.key);
      final was = a.fields[e.key];
      if (field?.transitions == null || was == null || e.value == null || '$was' == '${e.value}') continue;
      final to = '${e.value}';
      bool met(Transition t) {
        if (t.requires == null) return true;
        try {
          _checkRequirement(a, t.requires!, t);
          return true;
        } on ProjectException {
          return false;
        }
      }

      final path = field!.pathTo('$was', to, allowed: met) ?? field.pathTo('$was', to);
      if (path == null) {
        final allowed = field.reachableFrom('$was').map((r) => r.to);
        throw ProjectException(
          '${field.name}: "$was" can\'t become "$to"${allowed.isEmpty ? '' : '; it can become ${allowed.join(', ')}'}',
        );
      }
      for (final move in path) {
        if (move.requires case final r?) _checkRequirement(a, r, move);
      }
    }
    final changedStatus = newStatus != a.status;
    // A status that needs a field: moving into it without a value, or
    // clearing the value there, is refused.
    final after = {...a.fields, ...values};
    if (changedStatus || newType != a.type) {
      _checkNeeded(newType, newStatus, after);
    } else {
      _checkNeeded(newType, newStatus, after, only: values.keys);
    }
    a
      ..type = newType
      ..status = newType == null ? null : newStatus;
    for (final e in values.entries) {
      e.value == null ? a.fields.remove(e.key) : a.fields[e.key] = e.value;
    }
    if (ownFields.isNotEmpty) {
      a.ownFields = own;
      dropped.forEach(a.fields.remove);
    }
    _saveArtifact(a);
    if (ownFields.isNotEmpty) _rebuildSchema();
    if (changedStatus && a.isQuestion && a.status == ProjectSchema.answered) _foldEverywhere();
    _hideEverywhere();
    return a;
  }

  /// Moves [id] to [status] (see [setFields]).
  Artifact setStatus(String id, String status) => setFields(id, status: status);

  /// Whether [a] holds an answer: an `## Answer` section with text in its
  /// body, or a document its answer shaped.
  bool hasAnswer(Artifact a) =>
      templateSections(a.body).any((s) => s.heading == 'Answer' && s.text.split('\n').skip(1).any((l) => l.trim().isNotEmpty)) ||
      shapedBy(a.id).isNotEmpty;

  void _checkRequirement(Artifact a, String requirement, Transition move) {
    switch (requirement) {
      case 'answer':
        if (!hasAnswer(a)) {
          throw ProjectException(
            '${move.label}: "${a.title}" has no answer yet. Write it under "## Answer" in the question, '
            'or link it to what its answer shaped (relation shapes, question to document), then move it.',
          );
        }
      default:
        throw ProjectException('Unknown requirement "$requirement" on ${move.label}');
    }
  }

  /// Whether [a] carries [value] in field [key]: `type`, `status`, `tags`,
  /// or one of the project's fields (one of a list's values for a choices
  /// field).
  static bool carries(Artifact a, String key, String value) {
    final v = switch (key) {
      'type' => a.type,
      'status' => a.status,
      'tags' || 'tag' => a.tags,
      _ => a.fields[key],
    };
    return v is List ? v.any((x) => '$x' == value) : v != null && '$v' == value;
  }

  // ------------------------------------------------------------------ tags

  /// Tag colours, descriptions and groups, `{"version": 1, "colors":
  /// {"combat": "#d9534f"}, "descriptions": {"combat": "Fights and
  /// weapons"}, "groups": [{"name": "Play", "tags": ["combat"]}]}`. Tags
  /// without a colour get one derived from their name by the app.
  static const tagsFile = 'tags.json';

  Map<String, String> _tagColors = {};
  Map<String, String> _tagDescriptions = {};
  List<TagGroup> _tagGroups = const [];
  DateTime? _tagsStamp;

  /// The groups tags are listed under, in order: headings only, which
  /// change nothing about the tags. A tag is in one group at most.
  List<TagGroup> get tagGroups => List.unmodifiable(_tagGroups);

  /// The group [tag] is listed under, if any.
  TagGroup? tagGroupOf(String tag) => _tagGroups.where((g) => g.tags.contains(tag)).firstOrNull;

  /// [tags] under the groups they are listed in: each group in order with
  /// those of [tags] it holds, in its order, then the others (group null)
  /// in the order given. Groups holding none of them are left out.
  List<(TagGroup?, List<String>)> tagSections(Iterable<String> tags) {
    final given = tags.toList();
    final wanted = given.toSet();
    return [
      for (final g in _tagGroups)
        if (g.tags.any(wanted.contains)) (g, [for (final t in g.tags) if (wanted.contains(t)) t]),
      if (given.where((t) => tagGroupOf(t) == null).toList() case final rest when rest.isNotEmpty) (null, rest),
    ];
  }

  /// Colours chosen for tags, as `#rrggbb`.
  Map<String, String> get tagColors => Map.unmodifiable(_tagColors);

  /// Descriptions written for tags.
  Map<String, String> get tagDescriptions => Map.unmodifiable(_tagDescriptions);

  /// What [tag] means, if described.
  String? tagDescription(String tag) => _tagDescriptions[tag];

  bool _refreshTags() {
    final file = File(p.join(root, tagsFile));
    final stamp = file.existsSync() ? file.lastModifiedSync() : null;
    if (stamp == _tagsStamp) return false;
    _tagsStamp = stamp;
    var colors = <String, String>{};
    var descriptions = <String, String>{};
    var groups = <TagGroup>[];
    if (stamp != null) {
      try {
        final json = jsonDecode(file.readAsStringSync()) as Map;
        colors = {
          for (final e in (json['colors'] as Map? ?? {}).entries)
            if (e.value is String && _hexColor.hasMatch(e.value as String))
              '${e.key}': e.value as String,
        };
        descriptions = {
          for (final e in (json['descriptions'] as Map? ?? {}).entries)
            if (e.value is String && (e.value as String).trim().isNotEmpty) '${e.key}': (e.value as String).trim(),
        };
        groups = _cleanGroups([
          for (final g in (json['groups'] as List? ?? const []).whereType<Map>())
            if (g['name'] is String)
              TagGroup(
                g['name'] as String,
                [for (final t in (g['tags'] as List? ?? const [])) if (t is String) t],
                color: g['color'] is String && _hexColor.hasMatch(g['color'] as String) ? g['color'] as String : null,
              ),
        ]);
      } catch (e) {
        // Malformed JSON, or JSON of the wrong shape: keep the defaults.
        problems.add(Problem(file.path, 'Unreadable tag colours: $e'));
      }
    }
    final changed =
        !_sameMap(colors, _tagColors) || !_sameMap(descriptions, _tagDescriptions) || !_sameGroups(groups, _tagGroups);
    _tagColors = colors;
    _tagDescriptions = descriptions;
    _tagGroups = groups;
    return changed;
  }

  static bool _sameGroups(List<TagGroup> a, List<TagGroup> b) =>
      a.length == b.length &&
      [
        for (var i = 0; i < a.length; i++)
          a[i].name == b[i].name && a[i].color == b[i].color && a[i].tags.join('\n') == b[i].tags.join('\n'),
      ].every((x) => x);

  /// [groups] with trimmed, distinct names and each tag (normalised) in
  /// the first group that lists it only.
  static List<TagGroup> _cleanGroups(List<TagGroup> groups) {
    final names = <String>{};
    final seen = <String>{};
    return [
      for (final g in groups)
        if (g.name.trim().isNotEmpty && names.add(g.name.trim()))
          TagGroup(g.name.trim(), [
            for (final t in g.tags.map(normalizeTag))
              if (t.isNotEmpty && seen.add(t)) t,
          ], color: g.color),
    ];
  }

  /// Puts [tags] in group [group] (made, last, if new), after the tags it
  /// already lists; each leaves the group it was in. With no tags, only
  /// makes the group.
  void groupTags(String group, List<String> tags) {
    final name = group.trim();
    if (name.isEmpty) throw ProjectException('A group needs a name');
    final moved = [for (final t in tags.map(normalizeTag)) if (t.isNotEmpty) t];
    final next = [for (final g in _tagGroups) g.withTags([for (final t in g.tags) if (!moved.contains(t)) t])];
    final i = next.indexWhere((g) => g.name == name);
    if (i < 0) {
      next.add(TagGroup(name, moved));
    } else {
      next[i] = next[i].withTags([...next[i].tags, ...moved]);
    }
    _saveTags(groups: next);
  }

  /// Takes [tags] out of their groups: they are listed with the others.
  void ungroupTags(List<String> tags) {
    final out = tags.map(normalizeTag).toSet();
    _saveTags(groups: [for (final g in _tagGroups) g.withTags([for (final t in g.tags) if (!out.contains(t)) t])]);
  }

  /// Renames group [from] to [to], moves it to [index] in the order, and
  /// sets its [color] (`#rrggbb`, the colour of its tags that have none of
  /// their own; '' removes it), each when given.
  void updateTagGroup(String from, {String? to, int? index, String? color}) {
    if (color != null && color.isNotEmpty && !_hexColor.hasMatch(color)) {
      throw ProjectException('Colours look like #3a7bd5, not "$color"');
    }
    final i = _tagGroups.indexWhere((g) => g.name == from);
    if (i < 0) throw ProjectException('There is no tag group "$from": ${_tagGroups.map((g) => g.name).join(', ')}');
    final name = to?.trim() ?? from;
    if (name.isEmpty) throw ProjectException('A group needs a name');
    if (name != from && _tagGroups.any((g) => g.name == name)) throw ProjectException('There is already a group "$name"');
    final next = [..._tagGroups]..removeAt(i);
    final was = _tagGroups[i];
    final hue = color == null ? was.color : (color.isEmpty ? null : color.toLowerCase());
    next.insert((index ?? i).clamp(0, next.length), TagGroup(name, was.tags, color: hue));
    _saveTags(groups: next);
  }

  /// Removes group [name]; its tags stay, listed with the others.
  void removeTagGroup(String name) {
    if (!_tagGroups.any((g) => g.name == name)) throw ProjectException('There is no tag group "$name"');
    _saveTags(groups: [for (final g in _tagGroups) if (g.name != name) g]);
  }

  static final _hexColor = RegExp(r'^#[0-9a-fA-F]{6}$');

  static bool _sameMap(Map<String, String> a, Map<String, String> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  /// A tag as stored: no leading `#`, runs of spaces become `-`.
  static String normalizeTag(String tag) =>
      tag.trim().replaceFirst(RegExp(r'^#+'), '').replaceAll(RegExp(r'\s+'), '-');

  /// Every tag in use with how many artifacts carry it, most used first.
  Map<String, int> tagCounts() {
    final counts = <String, int>{};
    for (final a in artifacts) {
      for (final t in a.tags) {
        counts.update(t, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final keys = counts.keys.toList()
      ..sort((x, y) {
        final c = counts[y]!.compareTo(counts[x]!);
        return c != 0 ? c : x.toLowerCase().compareTo(y.toLowerCase());
      });
    return {for (final k in keys) k: counts[k]!};
  }

  /// Sets [tag]'s colour (`#rrggbb`), or goes back to the default with null.
  void setTagColor(String tag, String? color) {
    if (color != null && !_hexColor.hasMatch(color)) {
      throw ProjectException('Colours look like #3a7bd5, not "$color"');
    }
    final next = Map.of(_tagColors);
    color == null ? next.remove(tag) : next[tag] = color.toLowerCase();
    _saveTags(colors: next);
  }

  /// Sets what [tag] means, or removes its description with null or ''.
  void setTagDescription(String tag, String? description) {
    final next = Map.of(_tagDescriptions);
    final text = description?.trim() ?? '';
    text.isEmpty ? next.remove(tag) : next[tag] = text;
    _saveTags(descriptions: next);
  }

  /// Renames [from] to [to] on every artifact (merging with [to] if it is
  /// already in use) and moves its colour. Returns how many artifacts changed.
  int renameTag(String from, String to) {
    final target = normalizeTag(to);
    if (target.isEmpty) throw ProjectException('A tag needs a name');
    if (target == from) return 0;
    var changed = 0;
    for (final a in artifacts.where((a) => a.tags.contains(from)).toList()) {
      a.tags = [
        for (final t in a.tags)
          if (t != from) t else if (!a.tags.contains(target)) target,
      ];
      _saveArtifact(a);
      changed++;
    }
    final color = _tagColors[from];
    final description = _tagDescriptions[from];
    final grouped = tagGroupOf(from) != null;
    if (color != null || description != null || grouped) {
      // Its group goes to the new name, unless that one has its own.
      final targetGrouped = tagGroupOf(target) != null;
      _saveTags(
        colors: {...Map.of(_tagColors)..remove(from), if (color != null && !_tagColors.containsKey(target)) target: color},
        descriptions: {
          ...Map.of(_tagDescriptions)..remove(from),
          if (description != null && !_tagDescriptions.containsKey(target)) target: description,
        },
        groups: [
          for (final g in _tagGroups)
            g.withTags([
              for (final t in g.tags)
                if (t != from) t else if (!targetGrouped) target,
            ]),
        ],
      );
    }
    for (final k in artifacts.where((x) => x.kind == ArtifactKind.kanban).toList()) {
      final data = _readKanbanFile(k);
      var touched = false;
      for (final c in data.columns.where((c) => c.tag == from)) {
        c.tag = target;
        touched = true;
      }
      if (data.scope.tags.contains(from)) {
        data.scope = data.scope.copyWith(tags: {for (final t in data.scope.tags) t == from ? target : t}.toList());
        touched = true;
      }
      if (touched) writeKanban(k.id, data);
    }
    return changed;
  }

  void _saveTags({Map<String, String>? colors, Map<String, String>? descriptions, List<TagGroup>? groups}) {
    colors ??= _tagColors;
    descriptions ??= _tagDescriptions;
    groups = _cleanGroups(groups ?? _tagGroups);
    Map<String, String> sorted(Map<String, String> m) => {for (final k in m.keys.toList()..sort()) k: m[k]!};
    _journalled(
      p.join(root, tagsFile),
      _prettyJson.convert({
        'version': 1,
        'colors': sorted(colors),
        if (descriptions.isNotEmpty) 'descriptions': sorted(descriptions),
        if (groups.isNotEmpty)
          'groups': [
            for (final g in groups) {'name': g.name, 'color': ?g.color, 'tags': g.tags},
          ],
      }),
    );
    _tagColors = colors;
    _tagDescriptions = descriptions;
    _tagGroups = groups;
    _tagsStamp = File(p.join(root, tagsFile)).lastModifiedSync();
  }

  static const _dataFolders = [
    'items',
    'files',
    'boards',
    'relations',
    'comments',
    templatesDir,
  ];

  /// Fires (debounced) whenever something in the project folder changes.
  /// Callers then [refresh] to learn what.
  ///
  /// Each data folder is watched on its own: recursive watching is not
  /// reliable on Linux, where it only reports the top level.
  ///
  /// An OS watcher can give up, e.g. when a burst of changes overflows its
  /// buffer (on Windows the stream errors with "Directory watcher closed
  /// unexpectedly"). Events were lost then, so the folder's watcher is
  /// restarted and one change is reported for callers to re-scan.
  Stream<void> watch({Duration debounce = const Duration(milliseconds: 150)}) {
    late StreamController<void> controller;
    final subs = <String, StreamSubscription<FileSystemEvent>>{};
    final retries = <Timer>{};
    var closed = false;
    Timer? timer;

    void changed() {
      timer?.cancel();
      timer = Timer(debounce, () {
        if (!closed) controller.add(null);
      });
    }

    void onEvent(FileSystemEvent event) {
      // Atomic writes show up as a move from a temp file, so a move counts
      // when its destination is relevant.
      final paths = [
        event.path,
        if (event is FileSystemMoveEvent) ?event.destination,
      ];
      bool relevant(String path) {
        final name = p.basename(path);
        if (name.contains('.tmp-')) return false;
        // The root is watched for the tag colours and the schema only.
        return !p.equals(p.dirname(path), root) || name == tagsFile || name == fieldsFile;
      }

      if (!paths.any(relevant)) return;
      changed();
    }

    void watchFolder(String folder) {
      if (closed) return;
      void restart([Object? _]) {
        subs.remove(folder);
        if (closed) return;
        changed();
        late Timer retry;
        retry = Timer(const Duration(milliseconds: 250), () {
          retries.remove(retry);
          watchFolder(folder);
        });
        retries.add(retry);
      }

      try {
        final dir = Directory(p.join(root, folder))
          ..createSync(recursive: true);
        subs[folder] = dir.watch().listen(
          onEvent,
          onError: restart,
          onDone: restart,
          cancelOnError: true,
        );
      } on FileSystemException {
        restart(); // e.g. the drive is briefly unavailable: try again later
      }
    }

    controller = StreamController<void>(
      // '' is the root itself, for tags.json.
      onListen: () => [..._dataFolders, ''].forEach(watchFolder),
      onCancel: () async {
        closed = true;
        timer?.cancel();
        for (final retry in retries) {
          retry.cancel();
        }
        await Future.wait(subs.values.map((s) => s.cancel()));
      },
    );
    return controller.stream;
  }

  Iterable<Artifact> get artifacts => _items.values.values;
  Iterable<Relation> get relations => _relations.values.values;
  Iterable<CommentThread> get threads => _threads.values.values;

  Artifact? artifact(String id) => _items.values[id];
  Relation? relation(String id) => _relations.values[id];
  CommentThread? thread(String id) => _threads.values[id];

  String? pathOf(String id) => _items.pathOf[id];

  Artifact require(String id) =>
      artifact(id) ?? (throw ProjectException('No artifact with id "$id"'));

  /// Children of [parent] (top level when null), in tree order.
  List<Artifact> children(String? parent) =>
      artifacts.where((a) => a.parent == parent).toList()..sort(_treeOrder);

  /// Throws unless [parent] is null (the top level) or a folder: only
  /// folders hold other artifacts.
  void _requireFolder(String? parent) {
    if (parent == null) return;
    final a = require(parent);
    if (a.kind != ArtifactKind.folder) {
      throw ProjectException(
        '"${a.title}" is a ${a.kind.name}, not a folder: only folders hold other items',
      );
    }
  }

  /// An order that places a new sibling right after [a].
  double _orderAfter(Artifact a) {
    final siblings = children(a.parent);
    final i = siblings.indexWhere((s) => s.id == a.id);
    return i + 1 < siblings.length
        ? (a.order + siblings[i + 1].order) / 2
        : a.order + 1;
  }

  /// The nearest folder containing [id] (not [id] itself), or null at the
  /// top level.
  Artifact? folderOf(String id) =>
      ancestors(id).reversed.where((a) => a.kind == ArtifactKind.folder).firstOrNull;

  /// Root first, excluding [id] itself.
  List<Artifact> ancestors(String id) {
    final out = <Artifact>[];
    final seen = <String>{id};
    var current = artifact(id)?.parent;
    while (current != null && seen.add(current)) {
      final a = artifact(current);
      if (a == null) break;
      out.insert(0, a);
      current = a.parent;
    }
    return out;
  }

  List<Artifact> descendants(String id) {
    final out = <Artifact>[];
    void walk(String parent) {
      for (final c in children(parent)) {
        out.add(c);
        walk(c.id);
      }
    }

    walk(id);
    return out;
  }

  List<Relation> relationsOf(String id) => [
    for (final r in relations)
      if (r.from.artifact == id || r.to.artifact == id) r,
  ];

  List<Backlink> backlinks(String id) => [
    for (final a in artifacts)
      if (a.id != id)
        for (final link in extractLinks(a.body))
          if (link.target == id) Backlink(a, link),
  ];

  List<CommentThread> threadsFor(String? artifactId, {bool resolved = false}) =>
      threads
          .where(
            (t) =>
                (artifactId == null || t.artifact == artifactId) &&
                (resolved || !t.resolved),
          )
          .toList()
        ..sort((a, b) => a.created.compareTo(b.created));

  /// Reads a search as typed: `kind:board`, `#combat` or `tag:combat`,
  /// `type:idea`, `status:open` and a field's `key:value` filter (a value
  /// with spaces goes in quotes: `milestone:"Vertical slice"`); `key:none`
  /// for a field (or type, status, tags) left empty; `title:word` for words
  /// of the title only; `in:<folder id or title>` for what a folder holds,
  /// at any depth; `"a phrase"` for words side by side; and a leading `-`
  /// to exclude any of these (`-status:dropped`, `-draft`). Every other
  /// word is searched. Values are matched to the schema's spelling, so
  /// `priority:p1` finds P1.
  ///
  /// Terms side by side must all match. `OR` between two terms takes
  /// either, and binds them before the spaces do: `status:open priority:P1
  /// OR #urgent` is open, and P1 or urgent. Parentheses group terms:
  /// `(type:idea #biomes) OR (type:question status:open)`; `-(...)`
  /// excludes what the group matches.
  SearchQuery parseQuery(String text) {
    // The text cut into terms, "(", "-(", ")" and "OR"; quotes kept whole.
    final parts = <String>[];
    var i = 0;
    while (i < text.length) {
      final c = text[i];
      if (c.trim().isEmpty) {
        i++;
      } else if (c == '(' || c == ')') {
        parts.add(c);
        i++;
      } else if (c == '-' && i + 1 < text.length && text[i + 1] == '(') {
        parts.add('-(');
        i += 2;
      } else {
        final start = i;
        var quoted = false;
        while (i < text.length && (quoted || (text[i].trim().isNotEmpty && text[i] != '(' && text[i] != ')'))) {
          if (text[i] == '"') quoted = !quoted;
          i++;
        }
        parts.add(text.substring(start, i));
      }
    }
    // A ")" that closes nothing is dropped.
    var depth = 0;
    parts.removeWhere((p) {
      if (p == '(' || p == '-(') depth++;
      if (p != ')') return false;
      if (depth == 0) return true;
      depth--;
      return false;
    });
    var at = 0;
    String? peek() => at < parts.length ? parts[at] : null;
    late SearchQuery Function() all;
    // One term: a group, an excluded group, or a plain term (null when the
    // text runs out or a group closes).
    (SearchQuery?, String?, bool) term() {
      final p = peek();
      if (p == null || p == ')' || p == 'OR') return (null, null, false);
      at++;
      if (p == '(' || p == '-(') {
        final q = all();
        if (peek() == ')') at++;
        return (q, null, p == '-(');
      }
      return (null, p, false);
    }

    // Terms side by side, each perhaps with alternatives (`a OR b`).
    all = () {
      final plain = <String>[];
      final anyOf = <List<SearchQuery>>[];
      final noneOf = <SearchQuery>[];
      while (true) {
        if (peek() == 'OR' || peek() == 'AND') {
          at++; // A stray OR, or AND (the same as a space).
          continue;
        }
        final (group, word, not) = term();
        if (group == null && word == null) break;
        if (peek() != 'OR') {
          if (not) {
            noneOf.add(group!);
          } else if (group != null) {
            anyOf.add([group]);
          } else {
            plain.add(word!);
          }
          continue;
        }
        SearchQuery one((SearchQuery?, String?, bool) t) => t.$3
            ? SearchQuery('', noneOf: [t.$1!])
            : t.$1 ?? _parseTerms(t.$2!);
        final either = [one((group, word, not))];
        while (peek() == 'OR') {
          at++;
          final next = term();
          if (next.$1 == null && next.$2 == null) break;
          either.add(one(next));
        }
        anyOf.add(either);
      }
      final q = _parseTerms(plain.join(' '));
      return anyOf.isEmpty && noneOf.isEmpty
          ? q
          : SearchQuery(
              q.words,
              kind: q.kind,
              filters: q.filters,
              phrases: q.phrases,
              title: q.title,
              exclude: q.exclude,
              excludeFilters: q.excludeFilters,
              folder: q.folder,
              missing: q.missing,
              tests: q.tests,
              anyOf: anyOf,
              noneOf: noneOf,
            );
    };
    return all();
  }

  /// Terms side by side (no OR, no groups): see [parseQuery].
  SearchQuery _parseTerms(String text) {
    final words = <String>[];
    final phrases = <String>[];
    final title = <String>[];
    final exclude = <String>[];
    final filters = <(String, String)>[];
    final excludeFilters = <(String, String)>[];
    final missing = <String>[];
    final tests = <FieldTest>[];
    ArtifactKind? kind;
    String? folder;
    String canonical(String key, String value) {
      final low = value.toLowerCase();
      final known = switch (key) {
        'tags' => artifacts.expand((a) => a.tags).toSet(),
        'type' => _schema.types.keys,
        'status' => _schema.types.values.expand((t) => t.statuses.map((s) => s.value)),
        _ => _schema.fields[key]?.options.map((o) => o.value) ?? const <String>[],
      };
      return known.where((k) => k.toLowerCase() == low).firstOrNull ?? value;
    }

    // A value: one quoted (`"Vertical slice"`, taken as is), or unquoted,
    // where a list may quote its items (`milestone:"M1 Readable world",M2`).
    final token = RegExp(r'(-?)(?:([a-z][a-z0-9-]*):(?:"([^"]*)"(?=\s|$)|((?:"[^"]*"|[^\s"])+))|#(\S+)|"([^"]+)"|(\S+))');
    for (final m in token.allMatches(text)) {
      final not = m[1] == '-';
      void filter(String key, String value) => (not ? excludeFilters : filters).add((key, value));
      if (m[5] != null) {
        filter('tags', canonical('tags', normalizeTag(m[5]!)));
      } else if (m[6] != null) {
        (not ? exclude : phrases).add(m[6]!.toLowerCase());
      } else if (m[7] != null) {
        // A property still waiting for its value (`priority:` as it is
        // typed) asks nothing yet.
        if (RegExp(r'^[a-z][a-z0-9-]*:$').hasMatch(m[7]!)) {
          final k = m[7]!.substring(0, m[7]!.length - 1);
          if (const {'type', 'status', 'tag', 'tags', 'in', 'kind', 'title', 'created', 'updated'}.contains(k) ||
              _schema.fields.containsKey(k)) {
            continue;
          }
        }
        // A lone "-" is a word like any other.
        if (not || m[7] != '-') (not ? exclude : words).add(not ? m[7]!.toLowerCase() : m[7]!);
      } else {
        final key = m[2]!;
        final raw = m[3] ?? m[4]!;
        // A list's items, their quotes taken off.
        final items = m[3] != null
            ? [raw]
            : [for (final x in RegExp(r'"([^"]*)"|([^,]+)').allMatches(raw)) x[1] ?? x[2]!];
        final value = m[3] ?? (items.length == 1 ? items.single : raw);
        final asKind = key == 'kind' ? ArtifactKind.values.where((k) => k.name == value).firstOrNull : null;
        final known = key == 'type' || key == 'status' || key == 'tags' || _schema.fields.containsKey(key);
        final prop = key == 'tag' ? 'tags' : key;
        // Beyond one value (unquoted): a comparison, any value, any of several.
        if ((known || key == 'tag' || key == 'created' || key == 'updated') && m[3] == null) {
          final cmp = RegExp(r'^(>=|<=|>|<)(.+)$').firstMatch(value);
          if (cmp != null) {
            tests.add((key: prop, op: cmp[1]!, values: [cmp[2]!], not: not));
            continue;
          }
          final low = value.toLowerCase();
          if (low == 'any' || (low == 'none' && not)) {
            tests.add((key: prop, op: 'any', values: const [], not: false));
            continue;
          }
          if (items.length > 1) {
            final values = [
              for (final v in items)
                if (v.trim().isNotEmpty) canonical(prop, prop == 'tags' ? normalizeTag(v.trim()) : v.trim()),
            ];
            tests.add((key: prop, op: 'in', values: values, not: not));
            continue;
          }
        }
        if (asKind != null && !not) {
          kind = asKind;
        } else if (key == 'title' && !not) {
          title.addAll(value.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty));
        } else if (key == 'in' && !not) {
          folder = value;
        } else if (value.toLowerCase() == 'none' && (known || key == 'tag') && !not) {
          missing.add(key == 'tag' ? 'tags' : key);
        } else if (key == 'tag') {
          filter('tags', canonical('tags', normalizeTag(value)));
        } else if (known && key != 'tags') {
          filter(key, canonical(key, value));
        } else {
          (not ? exclude : words).add(not ? m[0]!.substring(1).toLowerCase() : m[0]!);
        }
      }
    }
    return SearchQuery(
      words.join(' '),
      kind: kind,
      filters: filters,
      phrases: phrases,
      title: title,
      exclude: exclude,
      excludeFilters: excludeFilters,
      folder: folder,
      missing: missing,
      tests: tests,
    );
  }

  /// Whether [a] passes test [t] (see [FieldTest]).
  static bool passes(Artifact a, FieldTest t) {
    final raw = switch (t.key) {
      'type' => a.type,
      'status' => a.status,
      'tags' => a.tags,
      'created' => a.created,
      'updated' => a.updated,
      _ => a.fields[t.key],
    };
    final values = switch (raw) {
      null => const <String>[],
      final List<Object?> l => [for (final x in l) '$x'],
      final String s when s.isEmpty => const <String>[],
      final v => ['$v'],
    };
    final ok = switch (t.op) {
      'any' => values.isNotEmpty,
      'in' => values.any(t.values.contains),
      final op => values.any((v) => _compares(v, t.values.first, op)),
    };
    return ok != t.not;
  }

  /// [v] against [w] by [op]: as numbers when both are, else as text, a
  /// timestamp cut to its day when [w] is a day.
  static bool _compares(String v, String w, String op) {
    final x = num.tryParse(v), y = num.tryParse(w);
    final c = x != null && y != null
        ? x.compareTo(y)
        : (w.length == 10 && v.length > 10 ? v.substring(0, 10) : v).compareTo(w);
    return switch (op) {
      '>' => c > 0,
      '>=' => c >= 0,
      '<' => c < 0,
      _ => c <= 0,
    };
  }

  /// The folder [idOrTitle] names: its id, else its title (case ignored).
  Artifact? resolveFolder(String idOrTitle) {
    final byId = artifact(idOrTitle);
    if (byId != null && byId.kind == ArtifactKind.folder) return byId;
    final low = idOrTitle.trim().toLowerCase();
    return artifacts.where((a) => a.kind == ArtifactKind.folder && a.title.toLowerCase() == low).firstOrNull;
  }

  /// Artifacts matching every word of [query] (in the title, body or tags),
  /// best first, and every filter: [kind], [tag] and [filters] (see
  /// [SearchQuery]). With no words, everything matching the filters.
  List<SearchHit> search(
    String query, {
    ArtifactKind? kind,
    String? tag,
    Iterable<(String, String)> filters = const [],
    int limit = 20,
  }) => find(
    SearchQuery(query, kind: kind, filters: [...filters, if (tag != null) ('tags', tag)]),
    limit: limit,
  ).hits;

  /// Everything [q] matches (see [parseQuery]), sorted by [sort]:
  /// `relevance` (title words first), `updated` or `created` (newest
  /// first) or `title`; the first [limit] of them, and how many there are
  /// in all (every one when [limit] is 0 or less). A folder
  /// [SearchQuery.folder] that doesn't exist matches nothing.
  ({List<SearchHit> hits, int total}) find(SearchQuery q, {int limit = 20, String sort = 'relevance'}) {
    List<String> termsOf(SearchQuery q) =>
        q.words.toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    // The words and phrases a match is scored on: those wanted anywhere
    // in the query, alternatives too.
    Iterable<String> wantedOf(SearchQuery q) sync* {
      yield* termsOf(q);
      yield* q.phrases;
      yield* q.title;
      for (final g in q.anyOf) {
        for (final b in g) {
          yield* wantedOf(b);
        }
      }
    }

    final wanted = wantedOf(q).toSet().toList();
    if (q.folder != null && resolveFolder(q.folder!) == null) return (hits: const [], total: 0);
    final folders = <String, String?>{};
    bool empty(Artifact a, String key) {
      final v = switch (key) {
        'type' => a.type,
        'status' => a.status,
        'tags' => a.tags,
        _ => a.fields[key],
      };
      return v == null || (v is List && v.isEmpty) || (v is String && v.isEmpty);
    }

    // An id on its own, as an agent names a document (`ncyjay66`, `[ncyjay66]`,
    // a link `[[ncyjay66|Title]]`, a block `ncyjay66#b3k9`): that artifact
    // first, at the block.
    final byId = RegExp(
      r'^\[{0,2}([a-z0-9]{4,})(?:#([\w-]+))?(?:\|[^\]]*)?\]{0,2}$',
      caseSensitive: false,
    ).firstMatch(q.words.trim());
    final idHit = byId == null ? null : artifact(byId[1]!.toLowerCase());
    // Whether [a] matches [q]; [words] false: its filters only.
    bool matches(Artifact a, SearchQuery q, {bool words = true}) {
      if (q.kind != null && a.kind != q.kind) return false;
      if (!q.filters.every((f) => carries(a, f.$1, f.$2))) return false;
      if (q.excludeFilters.any((f) => carries(a, f.$1, f.$2))) return false;
      if (!q.missing.every((k) => empty(a, k))) return false;
      if (!q.tests.every((t) => passes(a, t))) return false;
      if (q.folder case final f?) {
        final within = folders.putIfAbsent(f, () => resolveFolder(f)?.id);
        if (within == null || !ancestors(a.id).any((x) => x.id == within)) return false;
      }
      if (!q.anyOf.every((g) => g.any((b) => matches(a, b)))) return false;
      if (q.noneOf.any((b) => matches(a, b))) return false;
      if (!words) return true;
      final title = a.title.toLowerCase();
      final body = a.body.toLowerCase();
      bool anywhere(String t) => title.contains(t) || body.contains(t) || a.tags.contains(t);
      return termsOf(q).every(anywhere) &&
          q.phrases.every(anywhere) &&
          q.title.every(title.contains) &&
          !q.exclude.any(anywhere);
    }

    final hits = <SearchHit>[];
    for (final a in artifacts) {
      if (a == idHit && matches(a, q, words: false)) {
        hits.add(SearchHit(a, 1 << 30, null, byId![2]));
        continue;
      }
      if (!matches(a, q)) continue;
      final title = a.title.toLowerCase();
      final body = a.body.toLowerCase();
      if (wanted.isEmpty) {
        hits.add(SearchHit(a, 0, null, null));
        continue;
      }
      var score = 0;
      for (final t in wanted) {
        if (title.contains(t)) score += 10;
        score += t.allMatches(body).length.clamp(0, 5);
      }
      String? snippet;
      String? anchor;
      final doc = MarkdownDoc(a.body);
      var best = 0;
      for (final b in doc.blocks) {
        if (b.type == BlockType.embed) continue;
        final text = doc.blockText(b).toLowerCase();
        final count = wanted.where(text.contains).length;
        if (count > best) {
          best = count;
          snippet = _clip(stripAnchor(doc.blockText(b)).trim(), 240);
          anchor = b.anchor;
        }
      }
      hits.add(SearchHit(a, score, snippet, anchor));
    }
    switch (sort) {
      case 'updated':
        hits.sort((x, y) => y.artifact.updated.compareTo(x.artifact.updated));
      case 'created':
        hits.sort((x, y) => y.artifact.created.compareTo(x.artifact.created));
      case 'title':
        hits.sort((x, y) => x.artifact.title.toLowerCase().compareTo(y.artifact.title.toLowerCase()));
      default:
        hits.sort((x, y) => y.score.compareTo(x.score));
    }
    return (hits: limit <= 0 ? hits : hits.take(limit).toList(), total: hits.length);
  }

  /// The lines of document bodies matching [pattern] (a regular
  /// expression when [regex], else plain text; case ignored unless
  /// [caseSensitive]), each with its 1-based line number; within folder
  /// [within] (any depth) or artifact [only] when given. At most [limit]
  /// lines; `total` counts them all.
  ({List<({Artifact artifact, int line, String text})> lines, int total}) grepLines(
    String pattern, {
    bool regex = false,
    bool caseSensitive = false,
    String? within,
    String? only,
    int limit = 100,
  }) {
    final RegExp re;
    try {
      re = RegExp(regex ? pattern : RegExp.escape(pattern), caseSensitive: caseSensitive);
    } on FormatException catch (e) {
      throw ProjectException('Not a regular expression: ${e.message}');
    }
    final out = <({Artifact artifact, int line, String text})>[];
    var total = 0;
    for (final a in artifacts) {
      if (only != null && a.id != only) continue;
      if (within != null && !ancestors(a.id).any((x) => x.id == within)) continue;
      if (a.body.isEmpty) continue;
      final lines = a.body.split('\n');
      for (var i = 0; i < lines.length; i++) {
        if (!re.hasMatch(lines[i])) continue;
        total++;
        if (out.length < limit) out.add((artifact: a, line: i + 1, text: lines[i]));
      }
    }
    return (lines: out, total: total);
  }

  /// What looks wrong in the project, by kind: `broken link` (a [[link]]
  /// or embed to a missing artifact or anchor), `alone` (a document with
  /// no relation and no link either way), `question about nothing` (a
  /// question that questions no document), `same title` (two artifacts of
  /// one kind with one title) and `empty` (a document with no text). A
  /// document without a type is a plain note, not a problem. Each finding
  /// names the artifact and says what is wrong.
  Map<String, List<({Artifact artifact, String detail})>> findProblems() {
    final out = <String, List<({Artifact artifact, String detail})>>{};
    void add(String kind, Artifact a, String detail) =>
        out.putIfAbsent(kind, () => []).add((artifact: a, detail: detail));
    final linked = <String>{};
    for (final a in artifacts) {
      for (final link in extractLinks(a.body)) {
        final target = artifact(link.target);
        if (target == null) {
          add('broken link', a, 'links to [[${link.target}]], which does not exist (deleted?)');
          continue;
        }
        if (link.anchor != null && MarkdownDoc(target.body).blockByAnchor(link.anchor!) == null) {
          add(
            'broken link',
            a,
            'links to ^${link.anchor} in "${target.title}" [${target.id}], which has no such block',
          );
        }
        linked
          ..add(a.id)
          ..add(target.id);
      }
    }
    final related = {for (final r in relations) ...[r.from.artifact, r.to.artifact]};
    final titles = <String, Artifact>{};
    for (final a in artifacts) {
      // Folders of one name under different parents are a structure
      // (Ideas/ in every section), not a double.
      final key = '${a.kind.name}:${a.kind == ArtifactKind.folder ? '${a.parent}:' : ''}${a.title.trim().toLowerCase()}';
      if (titles[key] case final first?) {
        add('same title', a, 'has the same title as [${first.id}]');
      } else {
        titles[key] = a;
      }
      if (a.kind != ArtifactKind.document) continue;
      if (!related.contains(a.id) && !linked.contains(a.id)) add('alone', a, 'no relation, no link to or from it');
      // A question is about what it questions, or what its answer shaped.
      if (a.type == 'question' &&
          !relations.any((r) => (r.type == 'questions' || r.type == 'shapes') && r.from.artifact == a.id)) {
        add('question about nothing', a, 'questions no document and shaped none (create_artifact with about links one)');
      }
      if (a.body.trim().isEmpty) add('empty', a, 'has no text');
    }
    final docs = [for (final a in artifacts) if (a.kind == ArtifactKind.document) a];
    // A tag named like a status: state kept in tags (an imported project),
    // or a tag left over once the status was set.
    final statusOf = <String, String>{
      for (final t in schema.types.values)
        for (final s in t.statuses) s.value: t.key,
    };
    for (final a in docs) {
      for (final tag in a.tags) {
        final type = statusOf[tag];
        if (type == null) continue;
        add(
          'status in a tag',
          a,
          a.status == tag
              ? '#$tag repeats its status: remove the tag'
              : '#$tag is a status of $type: set_fields type and status, then remove the tag',
        );
      }
    }
    // Where most documents have a type, the ones without stand out.
    final typed = docs.where((a) => a.type != null).length;
    if (typed * 2 > docs.length) {
      for (final a in docs) {
        if (a.type == null) add('no type', a, 'has no type, where $typed of ${docs.length} documents have one');
      }
    }
    for (final b in artifacts.where((a) => a.kind == ArtifactKind.board)) {
      final Board board;
      try {
        board = readBoard(b.id);
      } on Object {
        continue;
      }
      for (final e in board.edges) {
        if (e.relation != null && relation(e.relation!) == null) {
          add('stale connector', b, 'connector ${e.id} draws relation ${e.relation}, which no longer exists');
        }
      }
      final cut = <String>[];
      for (final n in board.nodes) {
        final a = n.artifact == null ? null : artifact(n.artifact!);
        if (n.artifact != null && a == null) {
          add('missing card', b, 'node ${n.id} shows ${n.artifact}, which no longer exists');
        } else if (a != null && a.kind == ArtifactKind.document && !n.compact && cutCardNeeds(a, n.w, n.h) != null) {
          cut.add(n.id);
        }
      }
      for (final (kind, detail) in _layoutProblems(board)) {
        add(kind, b, detail);
      }
      // One line a board: a map can hold a hundred cards cut alike.
      if (cut.isNotEmpty) {
        add(
          'cut card',
          b,
          '${cut.length} document card(s) hide text they would show at their usual size (${cut.take(8).join(', ')}'
          '${cut.length > 8 ? ', ...' : ''}): update_board_nodes with fit, or scale_on_board',
        );
      }
    }
    return out;
  }

  /// Layout faults on [board] that a picture shows but a reader of its text
  /// cannot see, one line for each kind with a few node ids: cards over
  /// cards, nodes on a frame that doesn't hold them, frames side by side
  /// that touch, and connectors running across frames that hold neither of
  /// their ends.
  List<(String, String)> _layoutProblems(Board board) {
    final out = <(String, String)>[];
    String some(List<String> ids) => '${ids.take(6).join(', ')}${ids.length > 6 ? ', ...' : ''}';
    bool hit(Box a, Box b, [double gap = 0]) =>
        a.left < b.right + gap && b.left < a.right + gap && a.top < b.bottom + gap && b.top < a.bottom + gap;

    // Cards hiding one another. Pictures, shapes and stickies may carry
    // things on purpose, as may cards in a group.
    const covering = [ArtifactKind.document, ArtifactKind.kanban, ArtifactKind.web, ArtifactKind.board];
    final cards = [
      for (final n in board.nodes)
        if (n.type == BoardNodeType.artifact && n.group == null && covering.contains(artifact(n.artifact ?? '')?.kind)) n,
    ];
    final over = <String>[];
    for (var i = 0; i < cards.length; i++) {
      for (var j = i + 1; j < cards.length; j++) {
        if (hit(Board.boxOf(cards[i]), Board.boxOf(cards[j]))) over.add('${cards[i].id} and ${cards[j].id}');
      }
    }
    if (over.isNotEmpty) out.add(('overlap', '${over.length} pair(s) of cards overlap (${some(over)}): tidy_board'));

    final frames = [for (final n in board.nodes) if (n.type == BoardNodeType.frame) n];
    final stray = <String>[];
    for (final n in board.nodes) {
      if (n.type == BoardNodeType.frame) continue;
      final own = {for (final f in board.framesOf(n)) f.id};
      for (final f in frames) {
        if (!own.contains(f.id) && hit(Board.boxOf(n), Board.boxOf(f))) {
          stray.add('${n.id} on "${f.text ?? f.id}"');
          break;
        }
      }
    }
    if (stray.isNotEmpty) {
      out.add((
        'off frame',
        '${stray.length} node(s) lie on a frame that does not hold them (${some(stray)}): '
            'update_board_nodes with frame, or move them out',
      ));
    }

    final touching = <String>[];
    for (var i = 0; i < frames.length; i++) {
      for (var j = i + 1; j < frames.length; j++) {
        final (a, b) = (frames[i], frames[j]);
        if (board.frameOf(a.id)?.id == board.frameOf(b.id)?.id && hit(Board.boxOf(a), Board.boxOf(b), 20)) {
          touching.add('"${a.text ?? a.id}" and "${b.text ?? b.id}"');
        }
      }
    }
    if (touching.isNotEmpty) {
      out.add(('frames touching', '${touching.length} pair(s) of frames touch or overlap (${some(touching)}): tidy_board'));
    }

    final across = <String>[];
    for (final e in board.edges) {
      final route = board.routeOf(e);
      if (route == null || route.length < 2) continue;
      // The frames around either end, and those inside an end that is one.
      final own = <String>{e.from, e.to};
      for (final id in [e.from, e.to]) {
        if (board.node(id) case final n?) {
          own.addAll(board.framesOf(n).map((f) => f.id));
          if (n.type == BoardNodeType.frame) own.addAll(board.inside(n).map((m) => m.id));
        }
      }
      for (final f in frames) {
        if (!own.contains(f.id) && _routeCrosses(route, Board.boxOf(f))) {
          across.add('${e.id} across "${f.text ?? f.id}"');
          break;
        }
      }
    }
    if (across.isNotEmpty) {
      out.add((
        'connector across frame',
        '${across.length} connector(s) run across a frame that holds neither end (${some(across)}): '
            'arrange_by_connections on the whole board puts linked frames side by side; where every section '
            'links to others, some stay',
      ));
    }
    return out;
  }

  /// Whether the polyline [route] passes through the inside of [box] (its
  /// edge, less a margin, doesn't count), sampled every 10 units.
  static bool _routeCrosses(List<BoardPoint> route, Box box) {
    const margin = 6.0;
    for (var i = 1; i < route.length; i++) {
      final (x1, y1) = route[i - 1];
      final (x2, y2) = route[i];
      final steps = math.max(1, (math.sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1)) / 10).ceil());
      for (var s = 0; s <= steps; s++) {
        final x = x1 + (x2 - x1) * s / steps, y = y1 + (y2 - y1) * s / steps;
        if (x > box.left + margin && x < box.right - margin && y > box.top + margin && y < box.bottom - margin) {
          return true;
        }
      }
    }
    return false;
  }

  /// The whiteboards showing [id] as a card, and the Kanbans showing it,
  /// with the column it is in.
  List<({Artifact view, String? column})> shownOn(String id) {
    final out = <({Artifact view, String? column})>[];
    for (final v in artifacts) {
      try {
        if (v.kind == ArtifactKind.board) {
          if (readBoard(v.id).nodes.any((n) => n.artifact == id)) out.add((view: v, column: null));
        } else if (v.kind == ArtifactKind.kanban) {
          final column = readKanban(v.id).columns.where((c) => c.cards.contains(id)).firstOrNull;
          if (column != null) out.add((view: v, column: column.title));
        }
      } on Object {
        // An unreadable board or Kanban shows nothing.
      }
    }
    return out;
  }

  // ------------------------------------------------------------- artifacts

  Artifact createArtifact({
    required String title,
    ArtifactKind kind = ArtifactKind.document,
    String? parent,
    String body = '',
    List<String>? tags,
    String? type,
    String? status,
    Map<String, Object?> fields = const {},
    List<FieldDef> ownFields = const [],
    double? order,
    KanbanTemplate kanbanTemplate = KanbanTemplate.priority,
    String? template,
    String? url,
    bool blank = false,
  }) {
    _requireFolder(parent);
    if (kind.hasFilePayload) {
      throw ProjectException('Use importFile to create ${kind.name} artifacts');
    }
    if (kind == ArtifactKind.web) {
      url = webAddress(url ?? '');
      if (url == null) throw ProjectException('A web page needs an address (http or https)');
      if (title.trim().isEmpty) title = Uri.parse(url).host;
    }
    // Its template (its type) fills in what isn't given, unless [blank]
    // asks for none: tags, values, where it starts, its text.
    if (template != null) {
      if (type != null && type != template) throw ProjectException('A document of template $template is a $template, not a $type');
      requireTemplate(template);
      type = template;
    }
    final t = kind == ArtifactKind.document && !blank ? this.template(type) : null;
    if (type != null && kind != ArtifactKind.document) throw ProjectException('Only documents have a template');
    // A required field starts with its template's value, even blank.
    final rt = kind == ArtifactKind.document ? this.template(type) : null;
    if (rt != null) {
      for (final f in rt.fields.where((f) => f.required && f.key != DocTemplate.status)) {
        if (_blank(fields[f.key]) && rt.values[f.key] != null) fields = {...fields, f.key: rt.values[f.key]};
      }
    }
    if (t != null) {
      final start = t.values[DocTemplate.status];
      status ??= start is String ? start : null;
      tags = [...t.tags, ...?tags?.where((x) => !t.tags.contains(x))];
      fields = {
        for (final e in t.values.entries)
          if (e.key != DocTemplate.status) e.key: e.value,
        ...fields,
      };
      if (body.trim().isEmpty) body = t.body;
    }
    // What it is and where it stands, checked before anything is written.
    final def = _schema.type(type);
    if (type != null && def == null) throw ProjectException('There is no template "$type". Templates: ${_schema.types.keys.join(', ')}');
    if (type == null && status != null) throw ProjectException('A status needs a type');
    if (status != null && def!.status(status) == null) {
      throw ProjectException('${def.name} has no status "$status": ${def.statuses.map((x) => x.value).join(', ')}');
    }
    if (ownFields.isNotEmpty && kind != ArtifactKind.document) throw ProjectException('Only documents have fields');
    final own = <FieldDef>[];
    for (final f in ownFields) {
      if (own.any((x) => x.key == f.key)) throw ProjectException('Two fields "${f.key}"');
      own.add(_ownField(null, type, f));
    }
    for (final e in fields.entries) {
      if (_schema.check(e.key, e.value, type, own: own, exists: (x) => artifact(x) != null) case final why?) {
        throw ProjectException(why);
      }
    }
    // Made straight into a status further on, it needs what that status
    // needs; where its type starts, nothing yet.
    if (status != null && status != def?.start) _checkNeeded(type, status, fields);
    final now = nowIso();
    final a = Artifact(
      id: _freshArtifactId(),
      title: title.trim().isEmpty ? 'Untitled' : title.trim(),
      kind: kind,
      parent: parent,
      order: order ?? _nextOrder(parent),
      tags: tags,
      type: type,
      status: status ?? def?.start,
      fields: {
        for (final e in fields.entries)
          if (e.value != null) e.key: e.value,
      },
      ownFields: own,
      url: url,
      created: now,
      updated: now,
      body: body,
    );
    if (kind == ArtifactKind.board) {
      a.file = 'boards/${a.id}.board.json';
      _writeBoardFile(a.file!, Board());
    }
    if (kind == ArtifactKind.kanban) {
      a.file = 'boards/${a.id}.kanban.json';
      _journalled(
        p.join(root, a.file!),
        _prettyJson.convert(_kanbanFrom(kanbanTemplate, parent).toJson()),
      );
    }
    _saveArtifact(a, touch: false);
    return a;
  }

  /// Copies an external file into the project as a new artifact. Markdown and
  /// text become documents; everything else is stored under `files/`.
  Artifact importFile(String sourcePath, {String? parent, String? title}) {
    final source = File(sourcePath);
    if (!source.existsSync()) {
      throw ProjectException('No such file: $sourcePath');
    }
    _requireFolder(parent);
    final ext = p.extension(sourcePath);
    final kind = ArtifactKind.fromExtension(ext);
    final name = title ?? p.basenameWithoutExtension(sourcePath);
    // A flowchart becomes a whiteboard; another Mermaid diagram, a file.
    if (const ['.mmd', '.mermaid'].contains(ext.toLowerCase())) {
      final text = source.readAsStringSync();
      if (MermaidChart.looksLike(text)) return importMermaid(text, title: name, parent: parent).board;
    }
    if (kind == ArtifactKind.document) {
      var body = source.readAsStringSync();
      body = body.replaceFirst(
        RegExp(r'^---\r?\n[\s\S]*?\r?\n---[ \t]*\r?\n'),
        '',
      );
      return createArtifact(title: name, parent: parent, body: body);
    }
    return _storeMedia(kind, ext, name, parent, (dest) => source.copySync(dest));
  }

  /// A new whiteboard drawing Mermaid flowchart [source]: its shapes, lines
  /// and subgraphs (as frames), laid out along its direction. The board's
  /// notes keep the source, in a `mermaid` code block. [title] defaults to
  /// the chart's own, else "Flowchart". Returns the board and the
  /// statements left out because they could not be read. Throws a
  /// [ProjectException] when [source] is not a flowchart.
  ({Artifact board, List<String> skipped}) importMermaid(String source, {String? title, String? parent}) {
    final MermaidChart chart;
    try {
      chart = MermaidChart.parse(source);
    } on FormatException catch (e) {
      throw ProjectException(e.message);
    }
    final name = (title?.trim().isNotEmpty ?? false) ? title!.trim() : chart.title ?? 'Flowchart';
    final board = createArtifact(
      title: name,
      kind: ArtifactKind.board,
      parent: parent,
      body: mermaidNotes(source),
    );
    final clip = chart.toBoard();
    pasteOnBoard(board.id, clip.nodes, clip.edges);
    return (board: require(board.id), skipped: chart.skipped);
  }

  /// Draws Mermaid flowchart [source] on board [boardId], its top-left
  /// corner at [x], [y]. Returns what was added and the statements left out.
  ({List<BoardNode> nodes, List<BoardEdge> edges, List<String> skipped}) drawMermaid(
    String boardId,
    String source, {
    double x = 0,
    double y = 0,
  }) {
    final MermaidChart chart;
    try {
      chart = MermaidChart.parse(source);
    } on FormatException catch (e) {
      throw ProjectException(e.message);
    }
    final clip = chart.toBoard();
    final added = pasteOnBoard(boardId, clip.nodes, clip.edges, dx: x, dy: y);
    return (nodes: added.nodes, edges: added.edges, skipped: chart.skipped);
  }

  /// Stores [bytes] (a pasted picture, say) as a new media artifact whose
  /// kind follows [extension] (`.png`, `.jpg`, `.mp4`…), titled [title].
  Artifact importBytes(List<int> bytes, {required String extension, required String title, String? parent}) {
    _requireFolder(parent);
    final ext = extension.startsWith('.') ? extension : '.$extension';
    final kind = ArtifactKind.fromExtension(ext);
    if (kind == ArtifactKind.document || kind == ArtifactKind.folder) {
      throw ProjectException('Not a media file: $ext');
    }
    return _storeMedia(kind, ext, title.trim().isEmpty ? 'Untitled' : title.trim(), parent, (dest) {
      File(dest).writeAsBytesSync(bytes, flush: true);
    });
  }

  Artifact _storeMedia(ArtifactKind kind, String ext, String name, String? parent, void Function(String dest) write) {
    final now = nowIso();
    final id = _freshArtifactId();
    final file = 'files/$id${ext.toLowerCase()}';
    Directory(p.join(root, 'files')).createSync(recursive: true);
    _journal.remember(p.join(root, file));
    write(p.join(root, file));
    final a = Artifact(
      id: id,
      title: name,
      kind: kind,
      parent: parent,
      order: _nextOrder(parent),
      file: file,
      created: now,
      updated: now,
    );
    _saveArtifact(a, touch: false);
    return a;
  }

  Artifact updateArtifact(
    String id, {
    String? title,
    String? body,
    List<String>? tags,
    String? type,
    String? status,
    Map<String, Object?> fields = const {},
    String? url,
  }) {
    final a = require(id);
    if (url != null) {
      if (a.kind != ArtifactKind.web) throw ProjectException('"${a.title}" is not a web page');
      a.url = webAddress(url) ?? (throw ProjectException('Not a web address (http or https): $url'));
    }
    if (title != null && title.trim().isNotEmpty) a.title = title.trim();
    if (body != null) a.body = body;
    if (tags != null) a.tags = tags;
    if (type != null || status != null || fields.isNotEmpty) {
      // Checked like setFields; nothing is saved if they don't fit.
      final before = a.copy();
      try {
        return setFields(id, type: type, status: status, values: fields);
      } on ProjectException {
        _items.values[id] = before;
        rethrow;
      }
    }
    _saveArtifact(a);
    if (tags != null) _hideEverywhere();
    return a;
  }

  /// Replaces [oldText] with [newText] in the body; [oldText] must occur
  /// exactly once.
  Artifact editBody(String id, String oldText, String newText, {bool all = false}) =>
      editBodyMany(id, [(oldText, newText, all)]);

  /// Applies [edits] to the body of [id] in order, each `(old, new, all)`:
  /// `old` must occur exactly once, or at least once when `all` (then
  /// every occurrence is replaced). All or nothing: when one fails,
  /// nothing changes. [ifUpdated], when given, must be the document's
  /// `updated` stamp, so a body changed since it was read is not edited.
  /// The line (from 1) holding offset [at] of [body].
  static int _lineAt(String body, int at) => '\n'.allMatches(body.substring(0, at)).length + 1;

  /// Why [old] may not have been found in [body], as the end of a message:
  /// line numbers copied from a numbered read, or a line that differs only
  /// in spacing or case.
  static String _nearMiss(String body, String old) {
    if (RegExp(r'^\d+\t', multiLine: true).hasMatch(old)) {
      return '; its lines start with the line numbers of a numbered read: leave those out';
    }
    String squash(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
    final first = old.split('\n').map(squash).firstWhere((l) => l.isNotEmpty, orElse: () => '');
    if (first.isEmpty) return '';
    final lines = body.split('\n');
    final near = [
      for (var i = 0; i < lines.length; i++)
        if (squash(lines[i]).contains(first)) i + 1,
    ];
    if (near.isEmpty) return '; grep a few of its words, or read with line numbers, to find the passage';
    final n = near.first;
    return '; its first line differs only in spacing, case or line breaks from line $n'
        '${near.length > 1 ? ' (and ${near.length - 1} more)' : ''}: "${lines[n - 1].trim()}"';
  }

  /// What points at the anchors in [id]'s body, by anchor: documents that
  /// link to one, relations that start or end at one, comment threads on one.
  Map<String, List<String>> anchorUsers(String id) {
    final out = <String, List<String>>{};
    void use(String? anchor, String who) {
      if (anchor != null) out.putIfAbsent(anchor, () => []).add(who);
    }

    for (final b in artifacts) {
      for (final link in extractLinks(b.body)) {
        if (link.target == id) use(link.anchor, '"${b.title}" [${b.id}] links to it');
      }
    }
    for (final r in relations) {
      if (r.from.artifact == id) use(r.from.anchor, 'relation ${r.type} {${r.id}} starts at it');
      if (r.to.artifact == id) use(r.to.anchor, 'relation ${r.type} {${r.id}} ends at it');
    }
    for (final t in threadsFor(id)) {
      use(t.anchor, 'comment thread ${t.id} is on it');
    }
    return out;
  }

  /// Refuses [body] as the new body of [id] when it loses an anchor that
  /// something points at (see [anchorUsers]), naming what.
  void checkAnchorsKept(String id, String body) {
    final a = require(id);
    Set<String> anchors(String text) {
      final doc = MarkdownDoc(text);
      return doc.anchorsIn(0, doc.lines.length).toSet();
    }

    final had = anchors(a.body), kept = anchors(body);
    final lost = [
      for (final MapEntry(key: anchor, value: who) in anchorUsers(id).entries)
        if (had.contains(anchor) && !kept.contains(anchor)) '^$anchor (${who.join('; ')})',
    ];
    if (lost.isEmpty) return;
    throw ProjectException(
      'This edit would remove ${lost.length == 1 ? 'an anchor' : 'anchors'} in use: ${lost.join(', ')}. '
      'Keep each at the end of its block\'s last line (" ^name"), or drop_anchors: true to let them go',
    );
  }

  Artifact editBodyMany(
    String id,
    List<(String, String, bool)> edits, {
    String? ifUpdated,
    bool keepLinkedAnchors = false,
  }) {
    final a = require(id);
    _checkStamp(a, ifUpdated);
    var body = a.body;
    for (final (i, (oldText, newText, all)) in edits.indexed) {
      final count = oldText.isEmpty ? 0 : oldText.allMatches(body).length;
      final which = edits.length > 1 ? 'Edit ${i + 1}: text' : 'Text';
      if (oldText.isNotEmpty && oldText == newText) {
        final which = edits.length > 1 ? 'Edit ${i + 1}: ' : '';
        throw ProjectException('${which}old and new text are the same: nothing to change');
      }
      if (count == 0) throw ProjectException('$which to replace not found in "${a.title}"${_nearMiss(body, oldText)}');
      if (count > 1 && !all) {
        final at = [for (final m in oldText.allMatches(body).take(10)) _lineAt(body, m.start)];
        throw ProjectException(
          '$which to replace occurs $count times in "${a.title}" (lines ${at.join(', ')}${count > 10 ? ', ...' : ''}); '
          'include more context, replace by line numbers, or replace all',
        );
      }
      body = all ? body.replaceAll(oldText, newText) : body.replaceFirst(oldText, newText);
    }
    if (keepLinkedAnchors) checkAnchorsKept(id, body);
    a.body = body;
    _saveArtifact(a);
    return a;
  }

  /// Replaces lines [start] to [end] (1-based, inclusive) of the body of
  /// [id] with [text]; an [end] of `start - 1` inserts [text] before line
  /// [start] (one past the last line appends), and an empty [text] deletes
  /// the lines. [ifUpdated] as in [editBodyMany].
  Artifact replaceLines(
    String id,
    int start,
    int end,
    String text, {
    String? ifUpdated,
    bool keepLinkedAnchors = false,
  }) {
    final a = require(id);
    _checkStamp(a, ifUpdated);
    final lines = a.body.isEmpty ? <String>[] : a.body.split('\n');
    if (start < 1 || start > lines.length + 1 || end < start - 1 || end > lines.length) {
      throw ProjectException(
        'Lines $start to $end are not in "${a.title}", which has ${lines.length} line(s)',
      );
    }
    lines.replaceRange(start - 1, end, text.isEmpty && end >= start ? const [] : text.split('\n'));
    if (keepLinkedAnchors) checkAnchorsKept(id, lines.join('\n'));
    a.body = lines.join('\n');
    _saveArtifact(a);
    return a;
  }

  /// Adds [text] at the end of the body of [id], after one blank line
  /// (blank lines it starts with don't add more), ending with a newline.
  Artifact appendBody(String id, String text) {
    final a = require(id);
    final body = a.body.trimRight();
    final add = text.replaceFirst(RegExp(r'^([ \t]*\r?\n)+'), '').trimRight();
    a.body = body.isEmpty ? '$add\n' : '$body\n\n$add\n';
    _saveArtifact(a);
    return a;
  }

  void _checkStamp(Artifact a, String? ifUpdated) {
    if (ifUpdated != null && ifUpdated != a.updated) {
      throw ProjectException(
        '"${a.title}" changed since it was read (updated ${a.updated}): read it again before editing',
      );
    }
  }

  /// Moves [id] under [parent] (top level when null). It is placed after the
  /// sibling [after], first when [first] is set, and last otherwise.
  Artifact moveArtifact(
    String id, {
    String? parent,
    String? after,
    bool first = false,
  }) {
    final a = require(id);
    if (parent != null) {
      _requireFolder(parent);
      if (parent == id || ancestors(parent).any((x) => x.id == id)) {
        throw ProjectException('Cannot move an artifact inside itself');
      }
    }
    final siblings = children(parent).where((s) => s.id != id).toList();
    double order;
    if (after != null) {
      final index = siblings.indexWhere((s) => s.id == after);
      if (index < 0) {
        throw ProjectException('"$after" is not a child of the target parent');
      }
      final prev = siblings[index].order;
      order = index + 1 < siblings.length
          ? (prev + siblings[index + 1].order) / 2
          : prev + 1;
    } else if (first) {
      order = siblings.isEmpty ? 1 : siblings.first.order - 1;
    } else {
      order = siblings.isEmpty ? 1 : siblings.last.order + 1;
    }
    a
      ..parent = parent
      ..order = order;
    _saveArtifact(a);
    return a;
  }

  /// Renames [file] to [to], trying again for about a second while it is
  /// held open (a player letting go of it closes it a moment later).
  static void _renamePatiently(File file, String to) {
    for (var tries = 0; ; tries++) {
      try {
        file.renameSync(to);
        return;
      } on FileSystemException {
        if (tries >= 10) rethrow;
        sleep(const Duration(milliseconds: 100));
      }
    }
  }

  /// Moves the artifact (and its subtree when [recursive]) into
  /// `.stormcenter/trash`, together with its payload, relations and comment
  /// threads, and removes it from boards. Returns the ids of artifacts whose
  /// bodies still link to a removed artifact.
  ({List<String> removed, List<String> danglingIn}) deleteArtifact(
    String id, {
    bool recursive = false,
  }) {
    final a = require(id);
    final subtree = descendants(id);
    if (subtree.isNotEmpty && !recursive) {
      throw ProjectException(
        '"${a.title}" has ${subtree.length} descendant(s); delete recursively or move them first',
      );
    }
    final doomed = [a, ...subtree];
    final ids = {for (final x in doomed) x.id};
    final trash = p.join(
      root,
      stateDir,
      'trash',
      '${nowIso().replaceAll(':', '-')}-$id',
    );

    String trashed(String absolute) {
      final target = p.join(trash, p.relative(absolute, from: root));
      Directory(p.dirname(target)).createSync(recursive: true);
      return target;
    }

    // Payloads first, all or none: Windows will not move a file that a
    // program (a player, a PDF viewer) has open. Nothing else has changed
    // yet when one cannot move.
    final moved = <(String, String)>[];
    for (final x in doomed) {
      if (x.file == null) continue;
      final from = p.join(root, x.file!);
      if (!File(from).existsSync()) continue;
      final to = trashed(from);
      try {
        _renamePatiently(File(from), to);
      } on FileSystemException {
        for (final (back, there) in moved.reversed) {
          File(there).renameSync(back);
        }
        throw ProjectException(
          '"${x.title}" cannot be deleted while its file (${p.basename(from)}) is open in another program: '
          'close it there and delete again',
        );
      }
      moved.add((from, to));
    }
    for (final (from, to) in moved) {
      _journal.rememberMove(from, to);
    }

    void toTrash(String absolute) {
      final file = File(absolute);
      if (!file.existsSync()) return;
      final target = trashed(absolute);
      file.renameSync(target);
      _journal.rememberMove(absolute, target);
    }

    for (final x in doomed) {
      toTrash(_items.pathOf[x.id]!);
      _items.forget(x.id);
    }
    for (final r in relations.toList()) {
      if (ids.contains(r.from.artifact) || ids.contains(r.to.artifact)) {
        toTrash(_relations.pathOf[r.id]!);
        _relations.forget(r.id);
      }
    }
    for (final t in threads.toList()) {
      if (ids.contains(t.artifact)) {
        toTrash(_threads.pathOf[t.id]!);
        _threads.forget(t.id);
      }
    }
    // Where the cards were, so a restore puts them back.
    final onBoards = <String, Object?>{};
    final onKanbans = <String, Object?>{};
    for (final board in artifacts.where((x) => x.kind == ArtifactKind.board)) {
      final data = readBoard(board.id);
      final gone = {
        for (final n in data.nodes)
          if (n.artifact != null && ids.contains(n.artifact)) n.id,
      };
      if (gone.isEmpty) continue;
      onBoards[board.id] = {
        'nodes': [
          for (final n in data.nodes)
            if (gone.contains(n.id)) {...n.toJson(), 'frame': ?data.frameOf(n.id)?.id},
        ],
        'edges': [
          for (final e in data.edges)
            if (gone.contains(e.from) || gone.contains(e.to)) e.toJson(),
        ],
      };
      data.dropEnds(gone);
      data.nodes.removeWhere((n) => gone.contains(n.id));
      writeBoard(board.id, data);
    }
    for (final k in artifacts.where((x) => x.kind == ArtifactKind.kanban)) {
      final data = readKanban(k.id);
      var changed = false;
      for (final c in data.columns) {
        final before = c.cards.length;
        for (final (i, card) in c.cards.indexed) {
          if (!ids.contains(card)) continue;
          ((onKanbans[k.id] ??= <Object?>[]) as List).add({'column': c.id, 'index': i, 'card': card});
        }
        c.cards.removeWhere(ids.contains);
        changed |= c.cards.length != before;
      }
      if (ids.contains(data.scope.folder)) {
        data.scope = data.scope.copyWith(clearFolder: true);
        changed = true;
      }
      if (changed) writeKanban(k.id, data);
    }
    final entry = p.join(trash, trashEntryFile);
    Directory(trash).createSync(recursive: true);
    _journal.remember(entry);
    _atomicWrite(
      entry,
      const JsonEncoder.withIndent('  ').convert({
        'id': a.id,
        'title': a.title,
        'kind': a.kind.name,
        'deleted': nowIso(),
        'artifacts': [for (final x in doomed) x.id],
        'parent': ?a.parent,
        'boards': onBoards,
        'kanbans': onKanbans,
      }),
    );
    final dangling = [
      for (final x in artifacts)
        if (extractLinks(x.body).any((l) => ids.contains(l.target))) x.id,
    ];
    return (removed: ids.toList(), danglingIn: dangling);
  }

  // ----------------------------------------------------------------- trash

  /// In each deletion's folder in the trash: what was deleted and where its
  /// cards were.
  static const trashEntryFile = 'deleted.json';

  String get _trashDir => p.join(root, stateDir, 'trash');

  /// What the trash holds, newest first: one entry per deletion, named by
  /// its folder; [TrashEntry.count] counts the artifacts it took (a folder
  /// with its contents).
  List<TrashEntry> listTrash() {
    final dir = Directory(_trashDir);
    if (!dir.existsSync()) return const [];
    final out = <TrashEntry>[];
    for (final d in dir.listSync().whereType<Directory>()) {
      final name = p.basename(d.path);
      final file = File(p.join(d.path, trashEntryFile));
      Map<String, Object?> info = const {};
      if (file.existsSync()) {
        try {
          info = (jsonDecode(file.readAsStringSync()) as Map).cast();
        } on FormatException {
          // Read from its files below.
        }
      }
      // Without its record (deleted before there was one): from its items.
      final items = Directory(p.join(d.path, 'items'));
      final found = <Artifact>[
        if (items.existsSync())
          for (final f in items.listSync().whereType<File>().where((f) => f.path.endsWith('.md')))
            ?_tryParse(f),
      ];
      final id = info['id'] as String? ?? name.split('-').last;
      final top = found.where((a) => a.id == id).firstOrNull ?? found.firstOrNull;
      if (top == null && info.isEmpty) continue;
      out.add(
        TrashEntry(
          name: name,
          id: info['id'] as String? ?? top!.id,
          title: info['title'] as String? ?? top?.title ?? id,
          kind: ArtifactKind.values.where((k) => k.name == (info['kind'] ?? top?.kind.name)).firstOrNull ?? ArtifactKind.document,
          deleted: info['deleted'] as String? ?? _stampOf(name),
          count: (info['artifacts'] as List?)?.length ?? found.length,
        ),
      );
    }
    out.sort((x, y) => y.deleted.compareTo(x.deleted));
    return out;
  }

  static Artifact? _tryParse(File f) {
    try {
      return parseArtifact(f.readAsStringSync());
    } catch (_) {
      return null;
    }
  }

  /// The time in a trash folder's name (`2026-12-11T21-55-03.123Z-id`).
  static String _stampOf(String name) {
    final m = RegExp(r'^(\d{4}-\d\d-\d\d)T(\d\d)-(\d\d)-(\d\d)').firstMatch(name);
    return m == null ? '' : '${m[1]}T${m[2]}:${m[3]}:${m[4]}';
  }

  TrashEntry _trashEntry(String idOrName) {
    final all = listTrash();
    return all.where((e) => e.name == idOrName).firstOrNull ??
        all.where((e) => e.id == idOrName).firstOrNull ??
        (throw ProjectException('Nothing in the trash is "$idOrName"'));
  }

  /// Puts deletion [idOrName] (its folder's name, or the id of what was
  /// deleted: the latest such deletion) back: its artifacts, relations,
  /// comments and files where they were, its cards on the boards and
  /// Kanbans that still exist. Refused when something has taken a place
  /// it needs. Returns the artifacts restored.
  List<Artifact> restoreFromTrash(String idOrName) {
    final entry = _trashEntry(idOrName);
    final dir = p.join(_trashDir, entry.name);
    final files = [
      for (final f in Directory(dir).listSync(recursive: true).whereType<File>())
        if (p.relative(f.path, from: dir) != trashEntryFile) f,
    ];
    for (final f in files) {
      final back = p.join(root, p.relative(f.path, from: dir));
      if (File(back).existsSync()) {
        throw ProjectException('Cannot restore "${entry.title}": ${p.relative(back, from: root)} exists again');
      }
    }
    final info = File(p.join(dir, trashEntryFile)).existsSync()
        ? (jsonDecode(File(p.join(dir, trashEntryFile)).readAsStringSync()) as Map).cast<String, Object?>()
        : const <String, Object?>{};
    for (final f in files) {
      final back = p.join(root, p.relative(f.path, from: dir));
      Directory(p.dirname(back)).createSync(recursive: true);
      _journal.rememberMove(f.path, back);
      _renamePatiently(f, back);
    }
    final record = File(p.join(dir, trashEntryFile));
    if (record.existsSync()) {
      _journal.remember(record.path);
      record.deleteSync();
    }
    _removeEmpty(Directory(dir));
    refresh();
    // Its folder gone meanwhile: at the top level.
    final top = artifact(entry.id);
    if (top != null && top.parent != null && artifact(top.parent!) == null) {
      top.parent = null;
      _saveArtifact(top);
    }
    for (final MapEntry(key: boardId, :value) in ((info['boards'] as Map?) ?? const {}).entries) {
      if (artifact(boardId as String)?.kind != ArtifactKind.board) continue;
      final board = readBoard(boardId);
      final saved = (value as Map).cast<String, Object?>();
      final added = <String>{};
      for (final n in (saved['nodes'] as List? ?? const []).cast<Map>()) {
        final node = BoardNode.fromJson(n.cast());
        if (board.node(node.id) != null || artifact(node.artifact ?? '') == null) continue;
        board.nodes.add(node);
        added.add(node.id);
        if (board.node(n['frame'] as String? ?? '') case final f? when f.type == BoardNodeType.frame) {
          (f.members ??= []).add(node.id);
        }
      }
      for (final e in (saved['edges'] as List? ?? const []).cast<Map>()) {
        final edge = BoardEdge.fromJson(e.cast());
        if (board.edges.any((x) => x.id == edge.id)) continue;
        if (board.node(edge.from) == null || board.node(edge.to) == null) continue;
        board.edges.add(edge);
      }
      if (added.isNotEmpty) writeBoard(boardId, board);
    }
    for (final MapEntry(key: kanbanId, :value) in ((info['kanbans'] as Map?) ?? const {}).entries) {
      if (artifact(kanbanId as String)?.kind != ArtifactKind.kanban) continue;
      final data = readKanban(kanbanId);
      var changed = false;
      for (final c in (value as List).cast<Map>()) {
        final card = c['card'] as String;
        final column = data.columns.where((x) => x.id == c['column']).firstOrNull;
        if (column == null || artifact(card) == null || data.columns.any((x) => x.cards.contains(card))) continue;
        column.cards.insert((c['index'] as num).toInt().clamp(0, column.cards.length), card);
        changed = true;
      }
      if (changed) writeKanban(kanbanId, data);
    }
    final ids = [for (final x in (info['artifacts'] as List? ?? [entry.id])) x as String];
    return [for (final id in ids) ?artifact(id)];
  }

  /// Deletes trash entry [idOrName] for good: it cannot be undone. Only
  /// for the person using the app; the MCP server offers no such tool.
  void deleteFromTrash(String idOrName) {
    final entry = _trashEntry(idOrName);
    Directory(p.join(_trashDir, entry.name)).deleteSync(recursive: true);
  }

  /// Deletes everything in the trash for good (see [deleteFromTrash]).
  void emptyTrash() {
    final dir = Directory(_trashDir);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }

  static void _removeEmpty(Directory d) {
    if (!d.existsSync()) return;
    for (final sub in d.listSync().whereType<Directory>()) {
      _removeEmpty(sub);
    }
    if (d.listSync().isEmpty) d.deleteSync();
  }

  // ------------------------------------------------------- blocks & promote

  /// Finds a block by [anchor], [heading] title, a [snippet] of its text or
  /// its [blockIndex] in [MarkdownDoc.blocks],
  /// and returns its anchor, adding one if needed.
  String anchorBlock(
    String id, {
    String? anchor,
    String? heading,
    String? snippet,
    int? blockIndex,
  }) {
    final a = require(id);
    final doc = MarkdownDoc(a.body);
    final block = _findBlock(
      doc,
      a,
      anchor: anchor,
      heading: heading,
      snippet: snippet,
      blockIndex: blockIndex,
    );
    final String result;
    try {
      result = doc.ensureAnchor(block);
    } on ArgumentError catch (e) {
      throw ProjectException('${e.message}');
    }
    if (doc.text != a.body) {
      a.body = doc.text;
      _saveArtifact(a);
    }
    return result;
  }

  /// Turns a heading section or a single block into its own document, in
  /// the source's folder just after it, and leaves an embed (or, for a list
  /// item or with [asLink], a link) in its place. Relations, comment threads
  /// and links that pointed inside the moved text follow it.
  Artifact promote(
    String id, {
    String? anchor,
    String? heading,
    String? snippet,
    int? blockIndex,
    String? title,
    List<String>? tags,
    bool asLink = false,
  }) {
    final src = require(id);
    final doc = MarkdownDoc(src.body);
    final block = _findBlock(
      doc,
      src,
      anchor: anchor,
      heading: heading,
      snippet: snippet,
      blockIndex: blockIndex,
    );
    if (block.type == BlockType.embed) {
      throw ProjectException('That block is already an embedded artifact');
    }
    final (start, end) = doc.sectionRange(block);
    final moved = doc.lines.sublist(start, end);
    final movedAnchors = doc.anchorsIn(start, end).toSet();

    String newTitle;
    List<String> childLines;
    // An anchor on a line that does not survive the move points at the new
    // artifact as a whole.
    String? droppedAnchor;
    if (block.type == BlockType.heading) {
      newTitle = title ?? doc.headingTitle(block);
      childLines = shiftHeadings(moved.sublist(1), block.level + 1, 2);
      droppedAnchor = block.anchor;
    } else {
      newTitle = title ?? _deriveTitle(doc.blockText(block));
      childLines = block.type == BlockType.listItem ? _unlist(moved) : moved;
      // A short one-line block is all title: nothing is left for the body.
      final lines = _trimBlankLines(childLines);
      if (title == null && lines.length == 1 && stripAnchor(lines.single).trim() == newTitle) {
        childLines = [];
        droppedAnchor = block.anchor;
      }
    }
    childLines = _trimBlankLines(childLines);

    final child = createArtifact(
      title: newTitle,
      parent: src.parent,
      body: childLines.isEmpty ? '' : '${childLines.join('\n')}\n',
      tags: tags,
      order: _orderAfter(src),
    );

    final indent = moved.first.substring(
      0,
      moved.first.length - moved.first.trimLeft().length,
    );
    final List<String> replacement;
    if (block.type == BlockType.listItem) {
      replacement = ['$indent- [[${child.id}|${child.title}]]'];
    } else if (asLink) {
      replacement = ['$indent[[${child.id}|${child.title}]]'];
    } else {
      // Blank lines around the embed keep it a block of its own.
      replacement = [
        if (start > 0 && doc.lines[start - 1].trim().isNotEmpty) '',
        embedLine(child.id, child.title),
        if (end < doc.lines.length && doc.lines[end].trim().isNotEmpty) '',
      ];
    }
    doc.replaceLines(start, end, replacement);
    src.body = doc.text;
    _saveArtifact(src);

    _retarget(src.id, child.id, movedAnchors, droppedAnchor);
    return child;
  }

  // ------------------------------------------------------------- relations

  Relation link(
    Endpoint from,
    Endpoint to, {
    String type = 'related',
    String? note,
  }) {
    _checkEndpoint(from);
    _checkEndpoint(to);
    final r = Relation(
      id: _freshId(_relations.values),
      type: type.trim().isEmpty ? 'related' : type.trim(),
      from: from,
      to: to,
      note: note,
      created: nowIso(),
    );
    _saveRelation(r);
    return r;
  }

  /// Changes relation [relationId]'s [type] or [note]; with [reverse], it
  /// runs the other way, and so do the connectors drawing it.
  Relation updateRelation(String relationId, {String? type, String? note, bool reverse = false}) {
    final r =
        relation(relationId) ??
        (throw ProjectException('No relation with id "$relationId"'));
    if (type != null && type.trim().isNotEmpty) r.type = type.trim();
    if (note != null) r.note = note.trim().isEmpty ? null : note.trim();
    if (reverse) {
      final from = r.from;
      r
        ..from = r.to
        ..to = from;
      for (final b in artifacts.where((a) => a.kind == ArtifactKind.board).toList()) {
        final board = readBoard(b.id);
        var flipped = false;
        for (final e in board.edges.where((e) => e.relation == relationId)) {
          final (from, fromAt) = (e.from, e.fromAt);
          e
            ..from = e.to
            ..fromAt = e.toAt
            ..to = from
            ..toAt = fromAt
            ..points = e.points.reversed.toList();
          flipped = true;
        }
        if (flipped) writeBoard(b.id, board);
      }
    }
    _saveRelation(r);
    return r;
  }

  void unlink(String relationId) {
    if (relation(relationId) == null) {
      throw ProjectException('No relation with id "$relationId"');
    }
    final path = _relations.pathOf[relationId]!;
    _journal.remember(path);
    File(path).deleteSync();
    _relations.forget(relationId);
    // The connectors that drew it go with it.
    for (final b in artifacts.where((a) => a.kind == ArtifactKind.board).toList()) {
      final board = readBoard(b.id);
      final before = board.edges.length;
      board.edges.removeWhere((e) => e.relation == relationId);
      if (board.edges.length != before) writeBoard(b.id, board);
    }
  }

  // ------------------------------------------------------------- questions

  /// Relation type from a question to what it is about.
  static const questionsRelation = 'questions';

  /// Relation type from an answered question to a document its answer
  /// shaped: the decision it led to, or the idea it changed.
  static const shapesRelation = 'shapes';

  /// Creates a question (type `question`, status `open`) titled [question], in [parent]
  /// (a folder, or the top level), linked `questions` to [about] when given.
  /// [details] becomes its body.
  Artifact ask(
    String question, {
    Endpoint? about,
    String details = '',
    String? parent,
    String? template,
    List<String>? tags,
    Map<String, Object?> fields = const {},
    String? status,
  }) {
    if (about != null) _checkEndpoint(about);
    final text = details.trim();
    // A document like any other: the question template fills in what
    // isn't given.
    final q = createArtifact(
      title: question,
      parent: parent,
      type: ProjectSchema.question,
      body: text.isEmpty ? '' : '$text\n',
      template: template,
      tags: tags,
      fields: fields,
      status: status,
    );
    if (about != null) link(Endpoint(q.id), about, type: questionsRelation);
    return q;
  }

  /// Moves question [questionId] to `answered`. [text] is written into it
  /// under an `## Answer` heading; [shapes] is a document its answer shaped
  /// (the decision it led to), linked question → document. Without either,
  /// the question must already hold its answer.
  Artifact answer(String questionId, {String? text, String? shapes}) {
    final q = require(questionId);
    if (!q.isQuestion) throw ProjectException('"${q.title}" is not a question');
    if (shapes != null) {
      require(shapes);
      if (shapes == questionId) {
        throw ProjectException('A question cannot shape itself');
      }
      final already = relations.any(
        (r) =>
            r.type == shapesRelation &&
            r.from.artifact == questionId &&
            r.to.artifact == shapes,
      );
      if (!already) {
        link(Endpoint(questionId), Endpoint(shapes), type: shapesRelation);
      }
    }
    final answer = text?.trim() ?? '';
    if (answer.isNotEmpty) {
      final body = q.body.trimRight();
      final hasHeading = RegExp(r'^## Answer\s*$', multiLine: true).hasMatch(body);
      q.body = [
        if (body.isNotEmpty) '$body\n\n',
        if (!hasHeading) '## Answer\n\n',
        '$answer\n',
      ].join();
    }
    _saveArtifact(q);
    return q.status == ProjectSchema.answered ? q : setStatus(q.id, ProjectSchema.answered);
  }

  /// Sets the cards board [boardId] hides: those of the documents [query]
  /// (the search syntax; null or empty: none) matches leave it, now and
  /// whenever a document comes to match, closing their gaps, and come back
  /// when it no longer does (or the query changes): into the frame that
  /// held them, under what it holds, or loose where they were, with their
  /// connectors. Returns how many cards left and came back.
  ({int hidden, int shown}) setBoardHide(String boardId, String? query) {
    final board = readBoard(boardId);
    final q = query == null || query.trim().isEmpty ? null : query.trim();
    board.hide = q;
    writeBoard(boardId, board);
    return _syncHidden(boardId);
  }

  /// Boards that hide cards take off those that now match and bring back
  /// those that no longer do.
  void _hideEverywhere() {
    for (final b in artifacts.where((a) => a.kind == ArtifactKind.board && a.file != null).toList()) {
      final board = _tryReadBoard(b);
      if (board != null && (board.hide != null || board.hidden.isNotEmpty)) _syncHidden(b.id);
    }
  }

  ({int hidden, int shown}) _syncHidden(String boardId) {
    final board = readBoard(boardId);
    final match = board.hide == null
        ? const <String>{}
        : {for (final h in find(parseQuery(board.hide!), limit: 0).hits) h.artifact.id};
    String? cardOf(Map<String, Object?> h) => (h['node'] as Map)['artifact'] as String?;
    final back = [
      for (final h in board.hidden)
        if (artifact(cardOf(h) ?? '') != null && !match.contains(cardOf(h))) h,
    ];
    final gone = [for (final h in board.hidden) if (artifact(cardOf(h) ?? '') == null) h];
    final leave = [
      for (final n in board.nodes)
        if (n.type == BoardNodeType.artifact && match.contains(n.artifact)) n,
    ];
    if (back.isEmpty && gone.isEmpty && leave.isEmpty) return (hidden: 0, shown: 0);
    board.hidden
      ..removeWhere((h) => back.contains(h) || gone.contains(h))
      ..addAll([
        for (final n in leave)
          {
            'node': n.toJson(),
            'frame': ?board.frameOf(n.id)?.id,
            'edges': [
              for (final e in board.edges)
                if (e.from == n.id || e.to == n.id) e.toJson(),
            ],
          },
      ]);
    // Back: with their own ids when free, into their frame or where they were.
    final ids = {for (final n in board.nodes) n.id, for (final e in board.edges) e.id};
    final into = <String, List<String>>{};
    final restored = <String, String>{};
    for (final h in back) {
      final n = BoardNode.fromJson((h['node'] as Map).cast());
      final id = ids.contains(n.id) ? _freshKey(ids, 'n') : n.id;
      ids.add(id);
      restored[n.id] = id;
      final frame = h['frame'] as String?;
      final node = BoardNode.fromJson({...n.toJson(), 'id': id});
      if (frame != null && board.node(frame)?.type == BoardNodeType.frame) {
        // Aside for now; addToFrame puts it under what the frame holds.
        node
          ..x = board.nodes.map((m) => m.x + m.w).fold(0.0, math.max) + 400
          ..y = board.nodes.map((m) => m.y).fold(0.0, math.min);
        (into[frame] ??= []).add(id);
      }
      board.nodes.add(node);
    }
    for (final h in back) {
      for (final raw in (h['edges'] as List? ?? const [])) {
        final e = BoardEdge.fromJson((raw as Map).cast());
        final from = restored[e.from] ?? e.from, to = restored[e.to] ?? e.to;
        if ((from.isNotEmpty && board.node(from) == null) || (to.isNotEmpty && board.node(to) == null)) continue;
        if (e.relation != null && relation(e.relation!) == null) continue;
        if (e.relation != null && board.edges.any((x) => x.relation == e.relation)) continue;
        final id = ids.contains(e.id) ? _freshKey(ids, 'e') : e.id;
        ids.add(id);
        board.edges.add(BoardEdge.fromJson({...e.toJson(), 'id': id, 'from': from, 'to': to}));
      }
    }
    writeBoard(boardId, board);
    // Lines and plain connectors go with the card (they come back with it);
    // a relation's connector goes on its own, keeping the relation.
    if (leave.isNotEmpty) {
      final out = {for (final n in leave) n.id};
      removeFromBoard(boardId, [
        ...out,
        for (final e in board.edges)
          if (e.relation == null && (out.contains(e.from) || out.contains(e.to))) e.id,
      ], closeGaps: true);
    }
    for (final MapEntry(key: frame, value: nodes) in into.entries) {
      addToFrame(boardId, frame, nodes, below: true);
    }
    return (hidden: leave.length, shown: back.length);
  }

  /// Boards that fold answered questions take the cards of answered ones off.
  void _foldEverywhere() {
    for (final b in artifacts.where((a) => a.kind == ArtifactKind.board).toList()) {
      if (readBoard(b.id).foldAnswered) _foldAnswered(b.id);
    }
  }

  /// The answered questions on [board] that shaped a decided document with
  /// a card on it, each with the node of the first such card. A decision
  /// holds the design an answer led to, so its card can stand for the
  /// question; an idea the answer only refined can't.
  Map<BoardNode, BoardNode> _answeredOn(Board board) {
    final nodeOf = <String, BoardNode>{
      for (final n in board.nodes.reversed)
        if (n.artifact != null) n.artifact!: n,
    };
    return {
      for (final n in board.nodes)
        if (artifact(n.artifact ?? '') case final a? when a.isQuestion && a.status == ProjectSchema.answered)
          n: ?shapedBy(n.artifact!).where((a) => a.status == ProjectSchema.decided).map((a) => nodeOf[a.id]).nonNulls.firstOrNull,
    };
  }

  int _foldAnswered(String boardId) {
    final folded = _answeredOn(readBoard(boardId)).keys.map((n) => n.id).toList();
    if (folded.isNotEmpty) removeFromBoard(boardId, folded, closeGaps: true);
    return folded.length;
  }

  /// Sets whether board [boardId] shows answered questions as cards. Folded,
  /// an answered question that shaped a decided document with a card on the
  /// board leaves it (that card stands for it), now and whenever one is
  /// answered. Unfolded, each answered question that shaped a decision on
  /// the board comes back under that card, in its frame, and the frame (or the board)
  /// is arranged by connections. Returns how many cards left or came back.
  int foldAnswered(String boardId, bool fold) {
    final board = readBoard(boardId);
    if (board.foldAnswered == fold) return 0;
    board.foldAnswered = fold;
    writeBoard(boardId, board);
    if (fold) return _foldAnswered(boardId);

    final shown = {for (final n in board.nodes) ?n.artifact};
    final byFrame = <String?, List<String>>{};
    final decisions = board.nodes.where((n) => artifact(n.artifact ?? '')?.status == ProjectSchema.decided).toList();
    for (final answering in decisions) {
      for (final r in relations) {
        if (r.type != shapesRelation || r.to.artifact != answering.artifact) continue;
        final q = artifact(r.from.artifact);
        if (q == null || !q.isQuestion || q.status != ProjectSchema.answered || !shown.add(q.id)) continue;
        final (w, h) = estimateCardSize(q);
        final placed = placeOnBoard(boardId, [
          BoardNode(
            id: '',
            type: BoardNodeType.artifact,
            artifact: q.id,
            x: answering.x,
            y: answering.y + answering.h + 40,
            w: w,
            h: h,
          ),
        ]).single;
        final frame = readBoard(boardId).frameOf(answering.id)?.id;
        if (frame != null) addToFrame(boardId, frame, [placed.id]);
        (byFrame[frame] ??= []).add(placed.id);
      }
    }
    drawRelations(boardId, types: {shapesRelation});
    for (final frame in byFrame.keys) {
      arrangeByLinks(boardId, frameId: frame);
    }
    return byFrame.values.fold(0, (n, ids) => n + ids.length);
  }

  /// Opens answered question [questionId] again. What it shaped stays linked.
  Artifact reopen(String questionId) => setStatus(questionId, ProjectSchema.open);

  /// Questions (open or answered) linked as being about [id], newest first.
  List<Artifact> questionsAbout(String id) => _linkedFrom(id, questionsRelation, (a) => a.isQuestion);

  /// Documents the answer of question [questionId] shaped, oldest first.
  List<Artifact> shapedBy(String questionId) => [
    for (final r in relations)
      if (r.type == shapesRelation && r.from.artifact == questionId) ?artifact(r.to.artifact),
  ];

  /// Questions whose answer shaped document [id].
  List<Artifact> shapersOf(String id) => [
    for (final r in relations)
      if (r.type == shapesRelation && r.to.artifact == id) ?artifact(r.from.artifact),
  ];

  /// What question [questionId] is about, with the block when it has one.
  List<Endpoint> aboutOf(String questionId) => [
    for (final r in relations)
      if (r.type == questionsRelation &&
          r.from.artifact == questionId &&
          artifact(r.to.artifact) != null)
        r.to,
  ];

  List<Artifact> _linkedFrom(String to, String type, bool Function(Artifact) keep) {
    final found = <String, Relation>{};
    for (final r in relations) {
      if (r.type == type && r.to.artifact == to) {
        found.putIfAbsent(r.from.artifact, () => r);
      }
    }
    final rels = found.values.toList()
      ..sort((x, y) => y.created.compareTo(x.created));
    return [
      for (final r in rels)
        if (artifact(r.from.artifact) case final a? when keep(a)) a,
    ];
  }

  // -------------------------------------------------------------- comments

  /// Adds a comment to [threadId], or opens a new thread on [artifactId]
  /// (optionally on block [anchor], and on the [quote]d text inside it; or,
  /// on a whiteboard, [pin]ned to a node or a point). Replying reopens a
  /// resolved thread.
  CommentThread comment({
    String? threadId,
    String? artifactId,
    String? anchor,
    String? quote,
    BoardPin? pin,
    required String author,
    required String body,
  }) {
    final CommentThread t;
    if (threadId != null) {
      t = thread(threadId) ?? (throw ProjectException('No thread "$threadId"'));
      t.resolved = false;
    } else {
      if (artifactId == null) {
        throw ProjectException('Give either a thread id or an artifact id');
      }
      _checkEndpoint(Endpoint(artifactId, anchor));
      final q = quote?.trim();
      if (q != null && q.isNotEmpty && anchor == null) {
        throw ProjectException('A quote needs the anchor of the block it is in');
      }
      if (pin != null) {
        if (anchor != null) {
          throw ProjectException('A thread is either on a block or pinned on a board');
        }
        final board = readBoard(artifactId);
        if (pin.node case final n? when board.node(n) == null) {
          throw ProjectException('No node "$n" on this board');
        }
      }
      t = CommentThread(
        id: _freshId(_threads.values),
        artifact: artifactId,
        anchor: anchor,
        quote: q == null || q.isEmpty ? null : q,
        pin: pin,
        created: nowIso(),
      );
    }
    t.comments.add(
      Comment(id: newId(), author: author, body: body, created: nowIso()),
    );
    _saveThread(t);
    return t;
  }

  /// Where a pinned thread sits, in words: the node's kind and its text or
  /// title, or the point.
  String describePin(CommentThread t) {
    final pin = t.pin;
    if (pin == null) return 'not pinned';
    if (pin.node == null) return 'at (${pin.x!.round()}, ${pin.y!.round()})';
    final n = _tryReadBoard(require(t.artifact))?.node(pin.node!);
    if (n == null) return 'node ${pin.node} (gone)';
    final what = switch (n.type) {
      BoardNodeType.artifact => '"${artifact(n.artifact ?? '')?.title ?? n.artifact}" [${n.artifact}]',
      _ => '"${(n.text ?? '').replaceAll('\n', ' ')}"',
    };
    return '${n.type.name} ${n.id} $what';
  }

  /// Deletes thread [threadId] with all its comments.
  void deleteThread(String threadId) {
    if (thread(threadId) == null) throw ProjectException('No thread "$threadId"');
    final path = _threads.pathOf[threadId]!;
    _journal.remember(path);
    final file = File(path);
    if (file.existsSync()) file.deleteSync();
    _threads.forget(threadId);
  }

  /// Deletes comment [commentId] of thread [threadId]; the thread goes with
  /// its last comment.
  void deleteComment(String threadId, String commentId) {
    final t = thread(threadId) ?? (throw ProjectException('No thread "$threadId"'));
    final before = t.comments.length;
    t.comments.removeWhere((c) => c.id == commentId);
    if (t.comments.length == before) throw ProjectException('No comment "$commentId" in this thread');
    if (t.comments.isEmpty) {
      deleteThread(threadId);
    } else {
      _saveThread(t);
    }
  }

  CommentThread resolveThread(String threadId, {bool resolved = true}) {
    final t =
        thread(threadId) ?? (throw ProjectException('No thread "$threadId"'));
    t.resolved = resolved;
    _saveThread(t);
    return t;
  }

  // ---------------------------------------------------------------- boards

  Board readBoard(String id) {
    final a = require(id);
    if (a.kind != ArtifactKind.board || a.file == null) {
      throw ProjectException('"${a.title}" is not a whiteboard');
    }
    final file = File(p.join(root, a.file!));
    if (!file.existsSync()) return Board();
    return Board.fromJson((jsonDecode(file.readAsStringSync()) as Map).cast());
  }

  void writeBoard(String id, Board board) {
    final a = require(id);
    if (a.kind != ArtifactKind.board) {
      throw ProjectException('"${a.title}" is not a whiteboard');
    }
    final before = a.file == null ? null : _tryReadBoard(a);
    // Frames always wrap what they hold.
    board
      ..pruneFrames()
      ..pruneGroups()
      ..fitFrames();
    // A frame that grew moves aside what it now reaches.
    if (before != null) board.makeRoom(before);
    if (before != null) board.keepRoutes(before);
    a.file ??= 'boards/${a.id}.board.json';
    _writeBoardFile(a.file!, board);
    _saveArtifact(a);
    // Threads pinned to nodes that are gone stay where the node was.
    if (before == null) return;
    for (final t in threads.where((t) => t.artifact == id && t.pin?.node != null).toList()) {
      if (board.node(t.pin!.node!) != null) continue;
      final old = before.node(t.pin!.node!);
      if (old == null) continue;
      t.pin = BoardPin.at(old.x + old.w, old.y);
      _saveThread(t);
    }
  }

  Board? _tryReadBoard(Artifact a) {
    try {
      return readBoard(a.id);
    } on Object {
      return null;
    }
  }

  /// Adds nodes to a board. Nodes without a position go to the right of the
  /// existing content, four per row.
  List<BoardNode> placeOnBoard(String boardId, List<BoardNode> nodes) {
    final board = readBoard(boardId);
    for (final n in nodes) {
      if (n.type == BoardNodeType.artifact) {
        if (n.artifact == null) {
          throw ProjectException('Artifact node without an artifact id');
        }
        if (n.artifact == boardId) {
          throw ProjectException('A board cannot contain itself');
        }
        require(n.artifact!);
      }
      if (n.dash != null && !BoardEdge.dashKinds.contains(n.dash)) {
        throw ProjectException('No outline "${n.dash}": ${BoardEdge.dashKinds.join(', ')}');
      }
    }
    var right = 0.0;
    var top = 0.0;
    if (board.nodes.isNotEmpty) {
      right =
          board.nodes.map((n) => n.x + n.w).reduce((a, b) => a > b ? a : b) +
          80;
      top = board.nodes.map((n) => n.y).reduce((a, b) => a < b ? a : b);
    }
    // Nodes without a position go in rows of four, 40 apart, each row
    // below the tallest of the one before.
    var auto = 0;
    var rowTop = top, rowHeight = 0.0, rowX = right;
    final taken = {for (final n in board.nodes) n.id};
    final placed = <BoardNode>[];
    for (final n in nodes) {
      final node = BoardNode(
        id: _freshKey(taken, 'n'),
        type: n.type,
        x: n.x,
        y: n.y,
        w: n.w,
        h: n.h,
        artifact: n.artifact,
        text: n.text,
        shape: n.shape,
        sides: n.sides,
        color: n.color,
        stroke: n.stroke,
        fontSize: n.fontSize,
        strokeWidth: n.strokeWidth,
        dash: n.dash,
        view: n.view,
        members: n.type == BoardNodeType.frame ? [...?n.members] : null,
        group: n.group,
        compact: n.compact,
        kanbanView: n.kanbanView,
      );
      if (n.x.isNaN || n.y.isNaN) {
        if (auto > 0 && auto % 4 == 0) {
          rowTop += rowHeight + 60;
          rowHeight = 0;
          rowX = right;
        }
        node
          ..x = rowX
          ..y = rowTop;
        rowX += node.w + 40;
        if (node.h > rowHeight) rowHeight = node.h;
        auto++;
      }
      taken.add(node.id);
      // Frames go under the rest.
      if (node.type == BoardNodeType.frame) {
        board.nodes.insert(0, node);
      } else {
        board.nodes.add(node);
      }
      placed.add(node);
    }
    // Placed on a frame, a node joins it.
    board.regroup([for (final n in placed) n.id]);
    writeBoard(boardId, board);
    return placed;
  }

  /// The height of a card's header above a nested board's view.
  static const _nestedHeader = 44.0;

  /// Copies nodes [ids] of board [fromBoard] (with what frames among them
  /// hold, and the connectors among them) onto board [toBoard], their
  /// top-left corner at [x], [y]. Without a place, a copy on the same
  /// board goes just below the original, and one on another board to the
  /// right of its content. Returns what was added.
  ({List<BoardNode> nodes, List<BoardEdge> edges}) copyOnBoard(
    String fromBoard,
    List<String> ids, {
    String? toBoard,
    double? x,
    double? y,
  }) {
    final source = readBoard(fromBoard);
    for (final id in ids) {
      if (source.node(id) == null) throw ProjectException('No node "$id" on this board');
    }
    final clip = BoardClip.of(source, ids);
    final box = clip.bounds;
    if (box == null) throw ProjectException('Nothing to copy');
    final target = toBoard ?? fromBoard;
    double left, top;
    if (x != null && y != null) {
      (left, top) = (x, y);
    } else if (target == fromBoard) {
      (left, top) = (box.left, box.bottom + 80);
    } else {
      final there = readBoard(target).nodes;
      left = there.isEmpty ? 0 : there.map((n) => n.x + n.w).reduce(math.max) + 120;
      top = there.isEmpty ? 0 : there.map((n) => n.y).reduce(math.min);
    }
    return pasteOnBoard(target, clip.nodes, clip.edges, dx: left - box.left, dy: top - box.top);
  }

  /// Pastes [nodes] and [edges] (copied from a board, this one or another,
  /// as [BoardClip] holds them) onto board [boardId], moved by [dx], [dy]:
  /// each gets a new id, frames keep what they held, connectors keep their
  /// ends. A card whose artifact this project lacks is left out, with what
  /// joins it. A connector keeps its relation when the relation joins the
  /// two cards and isn't drawn on this board yet; else it stays a plain
  /// connector. What lands on a frame joins it. Returns what was added.
  ({List<BoardNode> nodes, List<BoardEdge> edges}) pasteOnBoard(
    String boardId,
    List<BoardNode> nodes,
    List<BoardEdge> edges, {
    double dx = 0,
    double dy = 0,
  }) {
    final board = readBoard(boardId);
    final taken = {for (final n in board.nodes) n.id};
    final ids = <String, String>{};
    final added = <BoardNode>[];
    // Pasted groups are groups of their own.
    final groups = <String, String>{};
    String? newGroup(String? g) => g == null ? null : groups.putIfAbsent(g, newId);
    for (final n in nodes) {
      if (n.type == BoardNodeType.artifact && (n.artifact == null || n.artifact == boardId || artifact(n.artifact!) == null)) {
        continue;
      }
      final copy = BoardNode.fromJson(n.toJson())
        ..x = n.x + dx
        ..y = n.y + dy
        ..group = newGroup(n.group);
      final id = _freshKey(taken, 'n');
      taken.add(id);
      ids[n.id] = id;
      added.add(BoardNode.fromJson({...copy.toJson(), 'id': id}));
    }
    for (final n in added) {
      if (n.type == BoardNodeType.frame) n.members = [for (final m in n.members ?? const <String>[]) ?ids[m]];
    }
    final drawn = {for (final e in board.edges) ?e.relation};
    final edgeIds = {for (final e in board.edges) e.id};
    final addedEdges = <BoardEdge>[];
    BoardPoint? shift(BoardPoint? p) => p == null ? null : (p.$1 + dx, p.$2 + dy);
    for (final e in edges) {
      final from = e.from.isEmpty ? '' : ids[e.from];
      final to = e.to.isEmpty ? '' : ids[e.to];
      if (from == null || to == null) continue;
      if ((from.isEmpty && e.fromAt == null) || (to.isEmpty && e.toAt == null)) continue;
      final copy = BoardEdge.fromJson(e.toJson())
        ..from = from
        ..to = to
        ..fromAt = shift(e.fromAt)
        ..toAt = shift(e.toAt)
        ..points = [for (final p in e.points) shift(p)!]
        ..group = newGroup(e.group);
      final r = e.relation == null ? null : relation(e.relation!);
      final a = added.where((n) => n.id == from).firstOrNull?.artifact;
      final b = added.where((n) => n.id == to).firstOrNull?.artifact;
      final joins = r != null && {r.from.artifact, r.to.artifact}.containsAll({a, b});
      if (!joins || drawn.contains(r.id)) copy.relation = null;
      if (copy.relation != null) drawn.add(copy.relation!);
      final id = _freshKey(edgeIds, 'e');
      edgeIds.add(id);
      addedEdges.add(BoardEdge.fromJson({...copy.toJson(), 'id': id}));
    }
    // Frames go under the rest.
    board.nodes
      ..insertAll(0, added.where((n) => n.type == BoardNodeType.frame))
      ..addAll(added.where((n) => n.type != BoardNodeType.frame));
    board.edges.addAll(addedEdges);
    // What lands on a frame joins it (what a pasted frame holds stays in it).
    final held = {for (final n in added) ...?n.members};
    board.regroup([for (final n in added) if (!held.contains(n.id)) n.id]);
    writeBoard(boardId, board);
    return (nodes: added, edges: addedEdges);
  }

  /// Draws a connector. Between two artifact nodes it also creates a relation
  /// unless [relationType] is null and [asRelation] is false, or stands for
  /// the existing relation [relationId].
  BoardEdge connectOnBoard(
    String boardId,
    String fromNode,
    String toNode, {
    String? label,
    String? relationType,
    bool asRelation = true,
    String? relationId,
  }) {
    final board = readBoard(boardId);
    final from =
        board.node(fromNode) ??
        (throw ProjectException('No node "$fromNode" on this board'));
    final to =
        board.node(toNode) ??
        (throw ProjectException('No node "$toNode" on this board'));
    if (relationId != null && relation(relationId) == null) {
      throw ProjectException('No relation with id "$relationId"');
    }
    var (a, b) = (fromNode, toNode);
    if (relationId == null &&
        from.artifact != null &&
        to.artifact != null &&
        (asRelation || relationType != null)) {
      // A relation that already joins the two documents is drawn, not
      // created again; the connector follows its direction.
      final existing = _relationBetween(from.artifact!, to.artifact!, relationType);
      if (existing != null) {
        relationId = existing.id;
        if (existing.from.artifact != from.artifact) (a, b) = (b, a);
      } else {
        relationId = link(
          Endpoint(from.artifact!),
          Endpoint(to.artifact!),
          type: relationType ?? 'related',
          note: label,
        ).id;
      }
    }
    // The same relation is drawn once per board.
    if (relationId != null) {
      for (final e in board.edges) {
        if (e.relation == relationId) return e;
      }
    }
    final edge = BoardEdge(
      id: _freshKey({for (final e in board.edges) e.id}, 'e'),
      from: a,
      to: b,
      label: label,
      relation: relationId,
    );
    board.edges.add(edge);
    writeBoard(boardId, board);
    return edge;
  }

  /// Draws a line on board [boardId], as the Line and Arrow tools do: from
  /// node [from] or free point [fromAt], to node [to] or point [toAt]. A
  /// drawing: it stands for no relation, whatever it joins. [heads] is one
  /// of [BoardEdge.headKinds].
  BoardEdge drawLine(
    String boardId, {
    String? from,
    BoardPoint? fromAt,
    String? to,
    BoardPoint? toAt,
    String heads = 'end',
    String? label,
    String? color,
  }) {
    final board = readBoard(boardId);
    for (final id in [?from, ?to]) {
      if (board.node(id) == null) throw ProjectException('No node "$id" on this board');
    }
    if ((from == null && fromAt == null) || (to == null && toAt == null)) {
      throw ProjectException('A line runs from a node or a point, to a node or a point');
    }
    if (!BoardEdge.headKinds.contains(heads)) {
      throw ProjectException('No arrowheads "$heads": ${BoardEdge.headKinds.join(', ')}');
    }
    if (color != null && !isBoardColor(color)) {
      throw ProjectException('No colour "$color": one of ${boardColors.join(', ')}, or #rrggbb');
    }
    final edge = BoardEdge(
      id: _freshKey({for (final e in board.edges) e.id}, 'e'),
      from: from ?? '',
      to: to ?? '',
      fromAt: from == null ? fromAt : null,
      toAt: to == null ? toAt : null,
      kind: BoardEdge.line,
      heads: heads,
      label: label,
      color: color,
    );
    board.edges.add(edge);
    writeBoard(boardId, board);
    return edge;
  }

  /// Turns drawn line [edgeId] between two cards into a connector for a
  /// relation of [type] between their documents (the one already joining
  /// them, if any). Its label becomes the relation's note.
  BoardEdge lineToRelation(String boardId, String edgeId, {String type = 'related'}) {
    final board = readBoard(boardId);
    final edge = board.edges.where((e) => e.id == edgeId).firstOrNull;
    if (edge == null) throw ProjectException('No connector "$edgeId" on this board');
    final a = board.node(edge.from)?.artifact, b = board.node(edge.to)?.artifact;
    if (a == null || b == null) throw ProjectException('Only a line between two cards can stand for a relation');
    var r = _relationBetween(a, b, type);
    r ??= link(Endpoint(a), Endpoint(b), type: type, note: edge.label);
    final i = board.edges.indexOf(edge);
    final forward = r.from.artifact == a;
    board.edges[i] = BoardEdge(
      id: edge.id,
      from: forward ? edge.from : edge.to,
      to: forward ? edge.to : edge.from,
      relation: r.id,
      color: edge.color,
      points: forward ? edge.points : edge.points.reversed.toList(),
    );
    // The same relation is drawn once per board.
    board.edges.removeWhere((e) => e.id != edge.id && e.relation == r!.id);
    writeBoard(boardId, board);
    return board.edges[i];
  }

  /// Turns connector [edgeId] into a drawn line (an arrow) that stands for
  /// nothing. Its relation goes, as when the connector is deleted, unless
  /// another connector on this board still draws it.
  BoardEdge connectorToLine(String boardId, String edgeId) {
    final board = readBoard(boardId);
    final edge = board.edges.where((e) => e.id == edgeId).firstOrNull;
    if (edge == null) throw ProjectException('No connector "$edgeId" on this board');
    final r = edge.relation;
    final label = edge.label ?? (r == null ? null : relation(r)?.note);
    edge
      ..kind = BoardEdge.line
      ..relation = null
      ..heads = 'end'
      ..label = label
      ..style ??= board.edgeStyle;
    writeBoard(boardId, board);
    if (r != null && !board.edges.any((e) => e.relation == r) && relation(r) != null) unlink(r);
    return edge;
  }

  /// A relation between artifacts [x] and [y], either way round, of
  /// [type] when given; one from [x] to [y] first.
  Relation? _relationBetween(String x, String y, String? type) {
    Relation? reverse;
    for (final r in relations) {
      if (type != null && r.type != type) continue;
      if (r.from.artifact == x && r.to.artifact == y) return r;
      if (r.from.artifact == y && r.to.artifact == x) reverse ??= r;
    }
    return reverse;
  }

  /// Draws on board [boardId] the relations between the artifacts it
  /// shows: a plain connector already joining two cards is tied to their
  /// relation (and turned to follow it), and a relation not yet drawn gets
  /// a connector. Relations of [types] only, when given. Returns how many
  /// connectors were tied and added.
  ({int tied, int added}) drawRelations(String boardId, {Set<String>? types}) {
    final board = readBoard(boardId);
    final nodeOf = <String, String>{};
    for (final n in board.nodes) {
      if (n.artifact != null) nodeOf.putIfAbsent(n.artifact!, () => n.id);
    }
    final drawn = {for (final e in board.edges) ?e.relation};
    final typeNames = {
      for (final r in relations) r.type,
      ...['related', 'expands', 'depends-on', 'contradicts', 'alternative-to', 'example-of'],
      questionsRelation,
      shapesRelation,
    };
    var tied = 0, added = 0;
    for (final r in relations) {
      if (drawn.contains(r.id) || (types != null && !types.contains(r.type))) continue;
      final from = nodeOf[r.from.artifact], to = nodeOf[r.to.artifact];
      if (from == null || to == null || from == to) continue;
      final plain = board.edges.where(
        (e) => e.relation == null && ((e.from == from && e.to == to) || (e.from == to && e.to == from)),
      ).firstOrNull;
      if (plain != null) {
        final i = board.edges.indexOf(plain);
        // A label that only named a type would hide the relation's own.
        final label = typeNames.contains(plain.label?.trim().toLowerCase()) ? null : plain.label;
        board.edges[i] = BoardEdge(id: plain.id, from: from, to: to, label: label, relation: r.id);
        tied++;
      } else {
        board.edges.add(BoardEdge(id: _freshKey({for (final e in board.edges) e.id}, 'e'), from: from, to: to, relation: r.id));
        added++;
      }
      drawn.add(r.id);
    }
    if (tied + added > 0) writeBoard(boardId, board);
    return (tied: tied, added: added);
  }

  /// Adds the tags [add] to, and removes [remove] from, each of [ids].
  /// Returns how many artifacts changed.
  /// Adds tags [add] to the artifacts [ids] (after their own, or before
  /// them when [first]: the first tag gives a card its colour) and removes
  /// [remove]. Returns how many changed.
  int tagArtifacts(
    Iterable<String> ids, {
    List<String> add = const [],
    List<String> remove = const [],
    bool first = false,
  }) {
    final adding = [for (final t in add) normalizeTag(t)]..removeWhere((t) => t.isEmpty);
    final removing = {for (final t in remove) normalizeTag(t)};
    final targets = [for (final id in ids) require(id)];
    var changed = 0;
    for (final a in targets) {
      final kept = [
        for (final t in a.tags)
          if (!removing.contains(t) && !(first && adding.contains(t))) t,
      ];
      final added = [
        for (final t in adding)
          if ((first || !a.tags.contains(t)) && !removing.contains(t)) t,
      ];
      final tags = first ? [...added, ...kept] : [...kept, ...added];
      final same = tags.length == a.tags.length && Iterable.generate(tags.length).every((i) => tags[i] == a.tags[i]);
      if (same) continue;
      updateArtifact(a.id, tags: tags);
      changed++;
    }
    return changed;
  }

  /// Applies partial updates (`x`, `y`, `w`, `h`, `text`, `color`, `shape`)
  /// to existing nodes.
  /// Applies partial updates to nodes. Moving a frame moves what it holds,
  /// unless that is moved too. A node moved into a frame's area becomes a
  /// member, and one moved out of it leaves; `frame` (a frame's id, or
  /// null) sets that instead. Frames then fit what they hold.
  void updateBoardNodes(String boardId, List<Map<String, Object?>> updates) {
    final board = readBoard(boardId);
    final named = {for (final u in updates) u['id']};
    final frames = {
      for (final f in board.nodes)
        if (f.type == BoardNodeType.frame) f.id: Board.boxOf(f),
    };
    final moved = <String>[];
    // Put in a frame without a place: under what it holds, after the write.
    final below = <String, List<String>>{};
    final fill = <String>{};
    for (final u in updates) {
      final id = u['id'] as String?;
      final node = id == null ? null : board.node(id);
      if (node == null) throw ProjectException('No node "$id" on this board');
      final dx = u['x'] is num ? (u['x'] as num) - node.x : 0;
      final dy = u['y'] is num ? (u['y'] as num) - node.y : 0;
      if (node.type == BoardNodeType.frame && (dx != 0 || dy != 0)) {
        for (final c in board.inside(node)) {
          if (named.contains(c.id)) continue;
          c
            ..x += dx
            ..y += dy;
        }
      }
      if (u['x'] is num) node.x = (u['x'] as num).toDouble();
      if (u['y'] is num) node.y = (u['y'] as num).toDouble();
      if (u['w'] is num) node.w = (u['w'] as num).toDouble();
      if (u['h'] is num) node.h = (u['h'] as num).toDouble();
      if (u.containsKey('text')) node.text = u['text'] as String?;
      if (u.containsKey('color')) {
        final c = u['color'] as String?;
        if (c != null && !isBoardColor(c) && !(c == BoardNode.noFill && node.type == BoardNodeType.shape)) {
          throw ProjectException('No colour "$c": one of ${boardColors.join(', ')}, #rrggbb, or none (shapes)');
        }
        node.color = c;
      }
      if (u.containsKey('stroke')) {
        final c = u['stroke'] as String?;
        if (c != null && !isBoardColor(c)) {
          throw ProjectException('No colour "$c": one of ${boardColors.join(', ')}, or #rrggbb');
        }
        node.stroke = c;
      }
      if (u.containsKey('fontSize')) node.fontSize = _size(u['fontSize'], 6, 400, 'fontSize');
      if (u.containsKey('strokeWidth')) node.strokeWidth = _size(u['strokeWidth'], 0.5, 40, 'strokeWidth');
      if (u.containsKey('dash')) {
        final d = u['dash'] is String && (u['dash'] as String).trim().isNotEmpty ? (u['dash'] as String).trim() : null;
        if (d != null && !BoardEdge.dashKinds.contains(d)) {
          throw ProjectException('No outline "$d": ${BoardEdge.dashKinds.join(', ')}');
        }
        node.dash = d;
      }
      if (u.containsKey('group')) {
        final g = u['group'] is String ? (u['group'] as String).trim() : '';
        node.group = g.isEmpty ? null : g;
      }
      if (u.containsKey('shape') || u.containsKey('sides')) {
        final shape = u.containsKey('shape') ? u['shape'] as String? : node.shape;
        node
          ..shape = BoardNode.shapeName(shape)
          ..sides = BoardNode.shapeSides(shape, (u['sides'] as num?)?.toInt() ?? node.sides);
      }
      if (u.containsKey('show')) {
        final a = artifact(node.artifact ?? '');
        if (a == null || a.kind != ArtifactKind.board) {
          throw ProjectException('Only a nested board card has a view ("$id" is not one)');
        }
        final r = u['show'];
        if (r == null) {
          node.view = null;
        } else if (r is List && r.length == 4 && r.every((v) => v is num) && (r[2] as num) > 0 && (r[3] as num) > 0) {
          // The card shows its board below a header; the region given is
          // fitted, centred, into what is left.
          final [x, y, w, h] = [for (final v in r) (v as num).toDouble()];
          final bodyH = math.max(node.h - _nestedHeader, 1.0);
          final zoom = math.min(node.w / w, bodyH / h).clamp(0.05, 4.0);
          node.view = BoardViewport(
            x: node.w / 2 - (x + w / 2) * zoom,
            y: bodyH / 2 - (y + h / 2) * zoom,
            zoom: zoom,
          );
        } else {
          throw ProjectException('show is [x, y, w, h], a region of the nested board, or null to fit it all');
        }
      }
      if (u.containsKey('kanban_view') || u['counts'] is bool) {
        final a = artifact(node.artifact ?? '');
        if (a == null || a.kind != ArtifactKind.kanban) {
          throw ProjectException('kanban_view and counts are for a Kanban card ("$id" is none)');
        }
        if (u.containsKey('kanban_view')) {
          final v = (u['kanban_view'] as String?)?.trim();
          node.kanbanView = v == null || v.isEmpty ? null : viewOf(readKanban(a.id), v).id;
          if (node.kanbanView?.isEmpty ?? false) node.kanbanView = null;
        }
        if (u['counts'] is bool) node.compact = u['counts'] as bool;
        if (u['w'] is! num && u['h'] is! num) {
          final (w, h) = kanbanCardSize(a.id, view: node.kanbanView, counts: node.compact);
          node
            ..w = w
            ..h = h;
        }
      }
      if (u['fit'] == true && node.type == BoardNodeType.shape) {
        // A shape: as draw_mermaid would size it for its text.
        final (w, h) = estimateShapeSize(node.text ?? '', node.shape, sides: node.sides, fontSize: node.fontSize);
        node
          ..w = w
          ..h = h;
      } else if (u['fit'] == true) {
        final a = artifact(node.artifact ?? '');
        if (a == null || (a.kind != ArtifactKind.document && a.kind != ArtifactKind.kanban)) {
          throw ProjectException('Only a document or Kanban card or a shape can be fitted to its content ("$id" is none)');
        }
        // A Kanban shows all its columns, at board scale. A document keeps
        // the card's width, so cards stay in their columns, and takes the
        // height of its text (up to 3:2), or with lead of its opening.
        final (w, h) = a.kind == ArtifactKind.kanban
            ? kanbanCardSize(a.id, view: node.kanbanView, counts: node.compact)
            : u['lead'] == true
            ? (node.w, estimateLeadHeight(a, width: node.w))
            : (node.w, estimateCardHeight(a, width: node.w, max: documentCardMaxHeight));
        node
          ..w = w
          ..h = h
          ..compact = a.kind == ArtifactKind.document ? u['lead'] == true : node.compact;
      }
      final to = u['frame'] as String?;
      if (u.containsKey('frame')) {
        if (to != null && to.isNotEmpty && u['x'] is! num && u['y'] is! num && board.frameOf(node.id)?.id != to) {
          // Checked now, joined after the write, under what it holds (in
          // the frame where it stands, it would stretch the frame).
          _setFrame(board, node, to);
          _setFrame(board, node, null);
          (below[to] ??= []).add(node.id);
        } else {
          _setFrame(board, node, to);
        }
      } else if (dx != 0 || dy != 0) {
        moved.add(node.id);
      }
      if (u['fill'] == true) {
        final f = to != null && to.isNotEmpty ? board.node(to) : board.frameOf(node.id);
        if (f == null) throw ProjectException('fill makes a card as wide as its frame; "$id" is in none');
        if (below[f.id]?.contains(node.id) ?? false) {
          fill.add(node.id);
        } else {
          _fillWidth(node, f.w - 2 * Board.framePadding);
          if (u['x'] is! num) node.x = f.x + Board.framePadding;
        }
      }
    }
    board.regroup(moved, frames: frames);
    writeBoard(boardId, board);
    for (final MapEntry(key: f, value: ids) in below.entries) {
      addToFrame(boardId, f, ids, below: true, fill: fill);
    }
  }

  /// Changes connectors of board [boardId]. Each update names one by `id`
  /// and sets any of `label`, `color` (a [boardColors] name or `#rrggbb`),
  /// `style` ([BoardEdge.styles]), `points` (where it bends, as `[x, y]`
  /// pairs), `heads` ([BoardEdge.headKinds]), `dash`
  /// ([BoardEdge.dashKinds]) and `width`; null or empty clears one. A
  /// drawn line's ends move with `from`/`to` (a node id) or
  /// `fromAt`/`toAt` (a free `[x, y]` point). [edgeStyle] sets how the
  /// board's connectors run when they have no style of their own.
  void updateBoardEdges(String boardId, List<Map<String, Object?>> updates, {String? edgeStyle}) {
    final board = readBoard(boardId);
    if (edgeStyle != null) {
      if (!BoardEdge.styles.contains(edgeStyle)) {
        throw ProjectException('No connector style "$edgeStyle": ${BoardEdge.styles.join(' or ')}');
      }
      board.edgeStyle = edgeStyle;
    }
    String? blank(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
    for (final u in updates) {
      final id = u['id'] as String?;
      final edge = board.edges.where((e) => e.id == id).firstOrNull;
      if (edge == null) throw ProjectException('No connector "$id" on this board');
      if (u.containsKey('label')) edge.label = blank(u['label']);
      if (u.containsKey('color')) {
        final c = blank(u['color']);
        if (c != null && !isBoardColor(c)) {
          throw ProjectException('No colour "$c": one of ${boardColors.join(', ')}, or #rrggbb');
        }
        edge.color = c;
      }
      if (u.containsKey('style')) {
        final st = blank(u['style']);
        if (st != null && !BoardEdge.styles.contains(st)) {
          throw ProjectException('No connector style "$st": ${BoardEdge.styles.join(' or ')}');
        }
        edge.style = st;
      }
      if (u.containsKey('heads')) {
        final h = blank(u['heads']);
        if (h != null && !BoardEdge.headKinds.contains(h)) {
          throw ProjectException('No arrowheads "$h": ${BoardEdge.headKinds.join(', ')}');
        }
        edge.heads = h;
      }
      if (u.containsKey('dash')) {
        final d = blank(u['dash']);
        if (d != null && !BoardEdge.dashKinds.contains(d)) {
          throw ProjectException('No line "$d": ${BoardEdge.dashKinds.join(', ')}');
        }
        edge.dash = d;
      }
      if (u.containsKey('width')) edge.width = _size(u['width'], 0.5, 40, 'width');
      if (u.containsKey('group')) {
        final g = u['group'] is String ? (u['group'] as String).trim() : '';
        edge.group = g.isEmpty ? null : g;
      }
      for (final start in [true, false]) {
        final key = start ? 'from' : 'to', at = start ? 'fromAt' : 'toAt';
        if (!u.containsKey(key) && !u.containsKey(at)) continue;
        if (!edge.isLine) throw ProjectException('Only a drawn line\'s ends move; a connector joins its two cards');
        final id = blank(u[key]);
        final point = u[at];
        if (id != null) {
          if (board.node(id) == null) throw ProjectException('No node "$id" on this board');
          start ? (edge..from = id..fromAt = null) : (edge..to = id..toAt = null);
        } else if (point is List && point.length == 2 && point[0] is num && point[1] is num) {
          final p = ((point[0] as num).toDouble(), (point[1] as num).toDouble());
          start ? (edge..from = ''..fromAt = p) : (edge..to = ''..toAt = p);
        } else {
          throw ProjectException('A line\'s end is a node id or an [x, y] point');
        }
      }
      if (u.containsKey('points')) {
        final raw = u['points'];
        edge.points = [
          for (final p in raw is List ? raw : const [])
            if (p is List && p.length == 2 && p[0] is num && p[1] is num)
              ((p[0] as num).toDouble(), (p[1] as num).toDouble())
            else
              throw ProjectException('Points are [x, y] pairs'),
        ];
      }
    }
    writeBoard(boardId, board);
  }

  /// Moves [node] into frame [frameId], or out of any frame when null or
  /// empty.
  void _setFrame(Board board, BoardNode node, String? frameId) {
    final to = frameId == null || frameId.isEmpty ? null : board.node(frameId);
    if (frameId != null && frameId.isNotEmpty && (to == null || to.type != BoardNodeType.frame)) {
      throw ProjectException('No frame "$frameId" on this board');
    }
    if (to != null && (to.id == node.id || board.inside(node).contains(to))) {
      throw ProjectException('A frame cannot hold itself');
    }
    board.frameOf(node.id)?.members!.remove(node.id);
    if (to != null) (to.members ??= []).add(node.id);
  }

  /// Puts nodes [ids] in frame [frameId] of board [boardId]. With [below],
  /// they are laid out under what the frame already holds, inside its
  /// padding, in rows as wide as the frame (or [rowWidth]). Those of
  /// [fill] take the width of the frame's inside (a row to themselves),
  /// a document card the height its text then needs.
  void addToFrame(
    String boardId,
    String frameId,
    List<String> ids, {
    bool below = false,
    double? rowWidth,
    Set<String> fill = const {},
  }) {
    final board = readBoard(boardId);
    final frame = board.node(frameId);
    if (frame == null || frame.type != BoardNodeType.frame) throw ProjectException('No frame "$frameId" on this board');
    final held = [
      for (final n in board.inside(frame))
        if (!ids.contains(n.id)) n,
    ];
    // Below, in rows as wide as the frame (one node at least).
    final left = frame.x + Board.framePadding;
    final limit = frame.x + (rowWidth ?? frame.w) - Board.framePadding;
    var x = left;
    var y = held.isEmpty
        ? frame.y + Board.frameTitleBand + Board.framePadding
        : held.map((n) => n.y + n.h).reduce(math.max) + 40;
    var rowHeight = 0.0;
    for (final id in ids) {
      final n = board.node(id) ?? (throw ProjectException('No node "$id" on this board'));
      _setFrame(board, n, frameId);
      if (fill.contains(id)) _fillWidth(n, limit - left);
      if (below) {
        if (x > left && x + n.w > limit) {
          x = left;
          y += rowHeight + 40;
          rowHeight = 0;
        }
        n
          ..x = x.roundToDouble()
          ..y = y.roundToDouble();
        x += n.w + 40;
        rowHeight = math.max(rowHeight, n.h);
      }
    }
    writeBoard(boardId, board);
  }

  /// Makes card [n] [width] wide; a document card takes the height its
  /// text then needs (its opening, for a compact one).
  void _fillWidth(BoardNode n, double width) {
    n.w = math.max(width, 80).roundToDouble();
    final a = artifact(n.artifact ?? '');
    // Counts scale with the card: it keeps their proportions.
    if (a?.kind == ArtifactKind.kanban && n.compact) {
      final (w, h) = kanbanCardSize(a!.id, view: n.kanbanView, counts: true);
      n.h = (h * n.w / w).roundToDouble();
      return;
    }
    if (a?.kind == ArtifactKind.document) {
      n.h = n.compact
          ? estimateLeadHeight(a!, width: n.w)
          : estimateCardHeight(a!, width: n.w, max: documentCardMaxHeight);
    }
  }

  /// Groups nodes [nodeIds] and connectors or lines [edgeIds] of board
  /// [boardId] (taking them out of any group they were in), so the app
  /// picks, moves and scales them as one. Returns the group's id.
  String groupOnBoard(String boardId, List<String> nodeIds, {List<String> edgeIds = const []}) {
    final board = readBoard(boardId);
    final nodes = [
      for (final id in nodeIds) board.node(id) ?? (throw ProjectException('No node "$id" on this board')),
    ];
    final edges = [
      for (final id in edgeIds)
        board.edges.where((e) => e.id == id).firstOrNull ??
            (throw ProjectException('No connector "$id" on this board')),
    ];
    if (nodes.toSet().length + edges.toSet().length < 2) throw ProjectException('A group takes at least two things');
    final group = newId();
    for (final n in nodes) {
      n.group = group;
    }
    for (final e in edges) {
      e.group = group;
    }
    writeBoard(boardId, board);
    return group;
  }

  /// Breaks up the groups that nodes, connectors or lines [ids] of board
  /// [boardId] are in. Returns how many groups that was.
  int ungroupOnBoard(String boardId, List<String> ids) {
    final board = readBoard(boardId);
    final wanted = ids.toSet();
    final groups = {
      for (final n in board.nodes)
        if (wanted.contains(n.id)) ?n.group,
      for (final e in board.edges)
        if (wanted.contains(e.id)) ?e.group,
    };
    if (groups.isEmpty) return 0;
    for (final n in board.nodes) {
      if (groups.contains(n.group)) n.group = null;
    }
    for (final e in board.edges) {
      if (groups.contains(e.group)) e.group = null;
    }
    writeBoard(boardId, board);
    return groups.length;
  }

  /// Draws a frame titled [title] around nodes [ids] of board [boardId],
  /// which become its members, and returns it. When they were all in one
  /// frame, the new frame goes in that one.
  BoardNode frameNodes(
    String boardId,
    List<String> ids, {
    String? title,
    String? color,
  }) {
    final board = readBoard(boardId);
    final nodes = [
      for (final id in ids) board.node(id) ?? (throw ProjectException('No node "$id" on this board')),
    ];
    if (nodes.isEmpty) throw ProjectException('Give the nodes to frame');
    final parents = {for (final n in nodes) board.frameOf(n.id)};
    final frame = BoardNode(
      id: _freshKey({for (final n in board.nodes) n.id}, 'n'),
      type: BoardNodeType.frame,
      text: title ?? '',
      color: color,
      members: [],
    );
    // Under what it frames.
    board.nodes.insert(0, frame);
    for (final n in nodes) {
      _setFrame(board, n, frame.id);
    }
    if (parents.length == 1 && parents.single != null) parents.single!.members!.add(frame.id);
    board.fitFrames();
    writeBoard(boardId, board);
    return frame;
  }

  /// Turns the rectangles among [ids] into frames, with the same place
  /// and size, drawn under everything. The title is the rectangle's text,
  /// else that of a text node lying in its top band, which goes. Returns
  /// the frames.
  List<BoardNode> shapesToFrames(String boardId, List<String> ids) {
    final board = readBoard(boardId);
    final frames = <BoardNode>[];
    final gone = <String>{};
    for (final id in ids) {
      final s = board.node(id);
      if (s == null || s.type != BoardNodeType.shape || (s.shape ?? 'rect') != 'rect') continue;
      var title = (s.text ?? '').trim();
      if (title.isEmpty) {
        final label = board.nodes.where(
          (t) =>
              t.type == BoardNodeType.text &&
              !gone.contains(t.id) &&
              t.x >= s.x - 1 &&
              t.x < s.x + s.w &&
              t.y >= s.y - 1 &&
              t.y < s.y + frameTitleBand,
        ).firstOrNull;
        if (label != null) {
          title = label.text ?? '';
          gone.add(label.id);
        }
      }
      s
        ..type = BoardNodeType.frame
        ..text = title.replaceFirst(RegExp(r'^#+\s*'), '').trim()
        ..shape = null
        ..sides = null
        ..dash = null;
      // A colour only a shape knows (a code) would paint the frame solid.
      if (s.color != null && s.color!.startsWith('#')) s.color = null;
      frames.add(s);
    }
    if (frames.isEmpty) return frames;
    board.dropEnds(gone);
    board.nodes
      ..removeWhere((n) => gone.contains(n.id) || frames.contains(n))
      ..insertAll(0, frames);
    // Each takes in what lies in it and is in no frame yet (smaller frames
    // first, so a frame drawn inside another holds its own).
    for (final f in frames) {
      f.members = [];
    }
    final loose = [
      for (final n in board.nodes)
        if (board.frameOf(n.id) == null) n.id,
    ];
    board.regroup(loose);
    writeBoard(boardId, board);
    return frames;
  }

  /// Room at the top of a frame for its title, in board units.
  static const frameTitleBand = Board.frameTitleBand;

  /// Lays nodes [ids] of board [boardId] out in a grid of [columns] (about
  /// square by default), [gap] apart, in reading order, from the top left
  /// of where they are. A frame moves with what it holds. Given a single
  /// frame, lays out what it holds instead (the frame then fits it). With
  /// [keepOrder], the order is that of [ids] (or of the frame's members)
  /// rather than where they stand.
  void arrangeNodes(String boardId, List<String> ids, {int? columns, double gap = 40, bool keepOrder = false}) {
    final board = readBoard(boardId);
    final picked = [
      for (final id in ids) board.node(id) ?? (throw ProjectException('No node "$id" on this board')),
    ];
    if (picked.isEmpty) return;
    BoardNode? frame;
    var units = picked;
    if (picked.length == 1 && picked.single.type == BoardNodeType.frame) {
      frame = picked.single;
      units = [
        for (final id in frame.members ?? const <String>[])
          ?board.node(id),
      ];
      if (units.isEmpty) return;
    } else {
      units = _topLevel(board, picked);
    }
    if (!keepOrder) {
      units.sort((a, b) {
        // Rows by where they sit: within 60 units counts as one row.
        final dy = a.y - b.y;
        if (dy.abs() > 60) return dy.sign.toInt();
        return a.x.compareTo(b.x);
      });
    }
    final b = _bounds(units);
    final origin = frame == null
        ? (x: b.left, y: b.top)
        : (x: frame.x + Board.framePadding, y: frame.y + frameTitleBand + Board.framePadding);
    final cols = (columns ?? _squareColumns(units)).clamp(1, units.length);
    final widths = List.filled(cols, 0.0);
    for (var i = 0; i < units.length; i++) {
      widths[i % cols] = widths[i % cols] > units[i].w ? widths[i % cols] : units[i].w;
    }
    var y = origin.y;
    for (var row = 0; row * cols < units.length; row++) {
      var x = origin.x;
      var tallest = 0.0;
      for (var c = 0; c < cols && row * cols + c < units.length; c++) {
        final n = units[row * cols + c];
        _moveWithContents(board, n, x - n.x, y - n.y);
        x += widths[c] + gap;
        if (n.h > tallest) tallest = n.h;
      }
      y += tallest + gap;
    }
    writeBoard(boardId, board);
  }

  /// Lays out what connectors join to node [rootId] of board [boardId] as a
  /// tree growing to the right of it ([down]: below it): each level a
  /// column (a row), each parent centred on its children, children in the
  /// order they stood. The root stays where it is. Only [ids] take part
  /// when given, else what shares the root's frame (or, for a loose root,
  /// what is loose). Connectors are followed both ways; drawn lines count.
  /// Returns the nodes laid out, the root first.
  List<BoardNode> arrangeTree(String boardId, String rootId, {List<String>? ids, bool down = false, double gap = 40}) {
    final board = readBoard(boardId);
    final root = board.node(rootId) ?? (throw ProjectException('No node "$rootId" on this board'));
    if (root.type == BoardNodeType.frame) throw ProjectException('A tree grows from a card or a shape, not a frame');
    final home = board.frameOf(root.id)?.id;
    final allowed = <String>{
      if (ids != null)
        for (final id in ids) (board.node(id) ?? (throw ProjectException('No node "$id" on this board'))).id
      else
        for (final n in board.nodes)
          if (n.type != BoardNodeType.frame && board.frameOf(n.id)?.id == home) n.id,
      root.id,
    };
    final next = <String, List<String>>{};
    for (final e in board.edges) {
      if (e.from.isEmpty || e.to.isEmpty || !allowed.contains(e.from) || !allowed.contains(e.to)) continue;
      next.putIfAbsent(e.from, () => []).add(e.to);
      next.putIfAbsent(e.to, () => []).add(e.from);
    }
    // Breadth first, so each node hangs from the nearest parent.
    final children = <String, List<BoardNode>>{};
    final seen = {root.id};
    final queue = [root];
    for (var i = 0; i < queue.length; i++) {
      final kids = [
        for (final id in next[queue[i].id] ?? const <String>[])
          if (seen.add(id)) board.node(id)!,
      ]..sort((a, b) => down ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
      children[queue[i].id] = kids;
      queue.addAll(kids);
    }
    // Across: the axis siblings line up on; along: the axis levels follow.
    double across(BoardNode n) => down ? n.w : n.h;
    double along(BoardNode n) => down ? n.h : n.w;
    final depth = {root.id: 0};
    final levelSize = <int, double>{};
    for (final n in queue) {
      final d = depth[n.id]!;
      for (final c in children[n.id]!) {
        depth[c.id] = d + 1;
      }
      levelSize[d] = math.max(levelSize[d] ?? 0, along(n));
    }
    final span = <String, double>{};
    double measure(BoardNode n) {
      final kids = children[n.id]!;
      final inner = kids.isEmpty ? 0.0 : kids.map(measure).reduce((a, b) => a + b) + gap * (kids.length - 1);
      return span[n.id] = math.max(across(n), inner);
    }

    measure(root);
    final levelStart = <int, double>{0: down ? root.y : root.x};
    for (var d = 1; levelSize.containsKey(d); d++) {
      levelStart[d] = levelStart[d - 1]! + levelSize[d - 1]! + gap * 2;
    }
    void place(BoardNode n, double start) {
      final at = start + (span[n.id]! - across(n)) / 2;
      final level = levelStart[depth[n.id]!]!;
      final (x, y) = down ? (at, level) : (level, at);
      _moveWithContents(board, n, x - n.x, y - n.y);
      var s = start + (span[n.id]! - (children[n.id]!.isEmpty ? 0 : _childrenSpan(children[n.id]!, span, gap))) / 2;
      for (final c in children[n.id]!) {
        place(c, s);
        s += span[c.id]! + gap;
      }
    }

    // The root keeps its place: the tree starts where that puts it.
    place(root, (down ? root.x : root.y) - (span[root.id]! - across(root)) / 2);
    // What takes part but hangs from nothing would lie under the tree: it
    // goes in a row below it, in the order it stood, and so does what that
    // row would then cover.
    final tree = _bounds(queue);
    bool covers(Box box, BoardNode n) =>
        n.x < box.right && box.left < n.x + n.w && n.y < box.bottom && box.top < n.y + n.h;
    final rowTop = tree.bottom + gap * 2;
    var x = tree.left;
    final row = <String>{};
    final busy = <Box>[tree];
    while (true) {
      final next = [
        for (final n in board.nodes)
          if (allowed.contains(n.id) && !seen.contains(n.id) && !row.contains(n.id) && busy.any((b) => covers(b, n)))
            n,
      ]..sort((a, b) => a.x.compareTo(b.x));
      if (next.isEmpty) break;
      for (final n in next) {
        _moveWithContents(board, n, x - n.x, rowTop - n.y);
        row.add(n.id);
        busy.add(Board.boxOf(n));
        x += n.w + gap;
      }
    }
    board.fitFrames();
    writeBoard(boardId, board);
    return queue;
  }

  static double _childrenSpan(List<BoardNode> kids, Map<String, double> span, double gap) =>
      kids.map((c) => span[c.id]!).reduce((a, b) => a + b) + gap * (kids.length - 1);

  /// Spreads apart what overlaps on board [boardId], keeping its layout:
  /// inside each frame, its members stay in their columns (and the frame
  /// fits them), then frames and loose nodes keep their rows; [gap] apart
  /// inside frames and twice that between them. Things only move right or
  /// down, by as much as needed. Returns how many nodes moved.
  /// Scales nodes [ids] of board [boardId] by [factor] as one piece: every
  /// node keeps its aspect ratio and its place in the layout, which grows
  /// or shrinks from the top-left corner of what was picked (inside a
  /// single frame, from its top-left corner within). A frame brings all it
  /// holds, and the bends of connectors among them follow. Frames then fit
  /// their contents. What lay wholly to the right of the picked nodes moves
  /// by what they grew in width, and what lay below by what they grew in
  /// height, so rows and columns of frames stay aligned; anything still
  /// overlapping is then pushed apart. Returns how many nodes changed size.
  int scaleNodes(String boardId, List<String> ids, double factor) {
    if (!(factor >= 0.25 && factor <= 4)) {
      throw ProjectException('factor is between 0.25 and 4, not $factor');
    }
    final board = readBoard(boardId);
    final picked = [
      for (final id in ids) board.node(id) ?? (throw ProjectException('No node "$id" on this board')),
    ];
    if (picked.isEmpty || factor == 1) return 0;
    final all = <String>{};
    void take(BoardNode n) {
      if (!all.add(n.id)) return;
      for (final id in n.members ?? const <String>[]) {
        if (board.node(id) case final m?) take(m);
      }
    }

    picked.forEach(take);
    final only = picked.length == 1 && picked.single.type == BoardNodeType.frame ? picked.single : null;
    final b = _bounds(picked);
    // The frames around what was picked grow with it rather than move.
    final around = {for (final n in picked) ...board.framesOf(n).map((f) => f.id)}..removeAll(all);
    final rest = [for (final n in board.nodes) if (!all.contains(n.id) && !around.contains(n.id)) n];
    final rightOf = {for (final n in rest) if (n.x >= b.right) n.id};
    final below = {for (final n in rest) if (n.y >= b.bottom) n.id};
    final ox = only == null ? b.left : only.x + Board.framePadding;
    final oy = only == null ? b.top : only.y + frameTitleBand + Board.framePadding;
    double sx(double x) => (ox + (x - ox) * factor).roundToDouble();
    double sy(double y) => (oy + (y - oy) * factor).roundToDouble();
    var sized = 0;
    for (final n in board.nodes) {
      if (!all.contains(n.id) || n == only) continue;
      n
        ..x = sx(n.x)
        ..y = sy(n.y);
      // A frame that holds something fits it below; an empty one scales.
      if (n.type != BoardNodeType.frame || (n.members?.isEmpty ?? true)) {
        n
          ..w = (n.w * factor).roundToDouble()
          ..h = (n.h * factor).roundToDouble();
        sized++;
      }
    }
    for (final e in board.edges) {
      if (all.contains(e.from) && all.contains(e.to)) {
        e.points = [for (final (x, y) in e.points) (sx(x), sy(y))];
      }
    }
    board.fitFrames();
    final grown = _bounds(picked);
    final dx = grown.right - b.right, dy = grown.bottom - b.bottom;
    for (final n in rest) {
      n
        ..x += rightOf.contains(n.id) ? dx : 0
        ..y += below.contains(n.id) ? dy : 0;
    }
    for (final e in board.edges) {
      if (rightOf.contains(e.from) && rightOf.contains(e.to) || below.contains(e.from) && below.contains(e.to)) {
        e.points = [
          for (final (x, y) in e.points)
            (x + (rightOf.contains(e.from) ? dx : 0), y + (below.contains(e.from) ? dy : 0)),
        ];
      }
    }
    board.fitFrames();
    writeBoard(boardId, board);
    tidyBoard(boardId);
    return sized;
  }

  int tidyBoard(String boardId, {double gap = 40}) {
    final board = readBoard(boardId);
    board.fitFrames();
    final before = {for (final n in board.nodes) n.id: (n.x, n.y, n.w, n.h)};
    void move(BoardNode n, double dx, double dy) => _moveWithContents(board, n, dx, dy);
    // Inner frames first, so outer ones fit around them.
    final frames = board.nodes.where((n) => n.type == BoardNodeType.frame).toList()
      ..sort((a, b) => board.framesOf(b).length.compareTo(board.framesOf(a).length));
    for (final f in frames) {
      _separate([
        for (final id in f.members ?? const <String>[])
          ?board.node(id),
      ], gap, move);
      board.fitFrames();
    }
    _separate([for (final n in board.nodes) if (board.frameOf(n.id) == null) n], gap * 2, move);

    var moved = 0;
    for (final n in board.nodes) {
      if (before[n.id] != (n.x, n.y, n.w, n.h)) moved++;
    }
    if (moved > 0) writeBoard(boardId, board);
    return moved;
  }

  /// Lays board [boardId] out by its connectors, inside frame [frameId]
  /// (with the frames it holds) or, without one, the whole board: inside
  /// each frame, innermost first, then at the top level. A node with a
  /// single connector, to something in the same frame, goes right below
  /// what it connects to; the rest are ordered so that what is connected
  /// ends up side by side, in balanced columns inside a frame and in rows
  /// at the top level. Frames fit what they hold. Returns how many nodes
  /// moved.
  int arrangeByLinks(String boardId, {String? frameId, double gap = 40}) {
    final board = readBoard(boardId);
    board.fitFrames();
    final before = {for (final n in board.nodes) n.id: (n.x, n.y)};
    final BoardNode? only = frameId == null
        ? null
        : board.node(frameId) ?? (throw ProjectException('No node "$frameId" on this board'));
    if (only != null && only.type != BoardNodeType.frame) throw ProjectException('"$frameId" is not a frame');
    final frames = [
      for (final f in board.nodes)
        if (f.type == BoardNodeType.frame && (only == null || f == only || board.framesOf(f).contains(only))) f,
    ]..sort((a, b) => board.framesOf(b).length.compareTo(board.framesOf(a).length));
    // Frames weigh links to what is outside them where it lies now, so a
    // few rounds let the inside and the whole settle together.
    for (var round = 0; round < 4; round++) {
      final start = {for (final n in board.nodes) n.id: (n.x, n.y)};
      for (final f in frames) {
        final items = [
          for (final id in f.members ?? const <String>[])
            ?board.node(id),
        ];
        _arrangeLinked(board, items, (x: f.x + Board.framePadding, y: f.y + frameTitleBand + Board.framePadding), gap, rows: false);
        board.fitFrames();
      }
      if (only == null) {
        final top = [for (final n in board.nodes) if (board.frameOf(n.id) == null) n];
        if (top.isNotEmpty) {
          final b = _bounds(top);
          _arrangeLinked(board, top, (x: b.left, y: b.top), gap * 2, rows: true);
        }
      }
      if (board.nodes.every((n) => start[n.id] == (n.x, n.y))) break;
    }
    var moved = 0;
    for (final n in board.nodes) {
      if (before[n.id] != (n.x, n.y)) moved++;
    }
    if (moved > 0) writeBoard(boardId, board);
    return moved;
  }

  /// Lays [items] (siblings: the members of one frame, or the top level)
  /// out from [origin] by their connectors; see [arrangeByLinks].
  void _arrangeLinked(Board board, List<BoardNode> items, ({double x, double y}) origin, double gap, {required bool rows}) {
    if (items.isEmpty) return;
    final index = {for (var i = 0; i < items.length; i++) items[i].id: i};
    // Which item each node on the board stands under (itself, or the item
    // frame that holds it).
    int? itemOf(String id) {
      if (index[id] case final i?) return i;
      final n = board.node(id);
      if (n == null) return null;
      for (final f in board.framesOf(n)) {
        if (index[f.id] case final i?) return i;
      }
      return null;
    }

    final weight = List.generate(items.length, (_) => <int, int>{});
    final degree = <String, int>{};
    for (final e in board.edges) {
      degree.update(e.from, (d) => d + 1, ifAbsent: () => 1);
      degree.update(e.to, (d) => d + 1, ifAbsent: () => 1);
      final a = itemOf(e.from), b = itemOf(e.to);
      if (a == null || b == null || a == b) continue;
      weight[a].update(b, (w) => w + 1, ifAbsent: () => 1);
      weight[b].update(a, (w) => w + 1, ifAbsent: () => 1);
    }

    // Where they are now, in reading order: what has no links keeps it.
    final reading = List.generate(items.length, (i) => i)
      ..sort((a, b) {
        final dy = items[a].y - items[b].y;
        if (dy.abs() > 60) return dy.sign.toInt();
        return items[a].x.compareTo(items[b].x);
      });

    // Satellites: a short node whose only connector leads to another item.
    // Of two that only link each other, the first in reading order leads.
    final satellites = <int, List<int>>{};
    final isSatellite = <int>{};
    for (final i in reading) {
      final n = items[i];
      // Only something short (a question, a note): a long document under
      // another makes a column far taller than the rest.
      if (n.type == BoardNodeType.frame || n.h > 700 || degree[n.id] != 1 || weight[i].length != 1) continue;
      final host = weight[i].keys.single;
      if (isSatellite.contains(host) || (satellites[i]?.isNotEmpty ?? false)) continue;
      isSatellite.add(i);
      (satellites[host] ??= []).add(i);
    }
    final anchors = [for (final i in reading) if (!isSatellite.contains(i)) i];

    // Order: start with the most connected; then, again and again, the one
    // most connected to the last few placed (the last counting most); when
    // nothing left is, the next in reading order.
    double linksOf(int i) => weight[i].values.fold(0.0, (a, b) => a + b);
    final left = {...anchors};
    final order = <int>[];
    while (left.isNotEmpty) {
      int? best;
      var bestScore = 0.0;
      if (order.isEmpty) {
        for (final i in anchors) {
          if (left.contains(i) && (best == null || linksOf(i) > bestScore)) {
            best = i;
            bestScore = linksOf(i);
          }
        }
      } else {
        for (final i in anchors) {
          if (!left.contains(i)) continue;
          var score = 0.0, decay = 1.0;
          for (var k = order.length - 1; k >= 0 && decay > 0.01; k--, decay *= 0.5) {
            score += (weight[i][order[k]] ?? 0) * decay;
          }
          if (score > bestScore) {
            best = i;
            bestScore = score;
          }
        }
        best ??= anchors.firstWhere(left.contains);
      }
      order.add(best!);
      left.remove(best);
    }

    // Lays an order out: where each item's top left goes.
    double unitW(List<int> u) => u.map((i) => items[i].w).reduce(math.max);
    double unitH(List<int> u) => u.map((i) => items[i].h).reduce((a, b) => a + b) + gap * (u.length - 1);
    List<(double, double)> layout(List<int> order) {
      final units = [
        for (final i in order) [i, ...?satellites[i]],
      ];
      final at = List.filled(items.length, (0.0, 0.0));
      void place(List<int> u, double x, double y) {
        for (final i in u) {
          at[i] = (x, y);
          y += items[i].h + gap;
        }
      }

      if (!rows) {
        // Columns filled top to bottom in order, split where the tallest
        // column comes out lowest.
        var area = 0.0, width = 0.0;
        for (final u in units) {
          area += unitW(u) * unitH(u);
          width += unitW(u);
        }
        final meanW = width / units.length;
        final cols = math.sqrt(area / (meanW * meanW)).round().clamp(1, units.length);
        final hs = units.map(unitH).toList();
        final prefix = [0.0];
        for (final h in hs) {
          prefix.add(prefix.last + h + gap);
        }
        double span(int a, int b) => prefix[b] - prefix[a] - gap;
        // best[c][j]: the lowest tallest column for the first j units in c
        // columns; cut[c][j]: where the last of those columns starts.
        final n = units.length;
        final best = List.generate(cols + 1, (_) => List.filled(n + 1, double.infinity));
        final cut = List.generate(cols + 1, (_) => List.filled(n + 1, 0));
        best[0][0] = 0;
        for (var c = 1; c <= cols; c++) {
          for (var j = c; j <= n; j++) {
            for (var k = c - 1; k < j; k++) {
              final v = math.max(best[c - 1][k], span(k, j));
              if (v < best[c][j]) {
                best[c][j] = v;
                cut[c][j] = k;
              }
            }
          }
        }
        final starts = <int>[];
        for (var c = cols, j = n; c > 0; c--) {
          j = cut[c][j];
          starts.insert(0, j);
        }
        var x = origin.x;
        for (var c = 0; c < cols; c++) {
          final end = c + 1 < cols ? starts[c + 1] : n;
          var y = origin.y, colW = 0.0;
          for (var k = starts[c]; k < end; k++) {
            place(units[k], x, y);
            y += hs[k] + gap;
            colW = math.max(colW, unitW(units[k]));
          }
          x += colW + gap;
        }
      } else {
        // Rows about the shape of a screen, filled in order.
        var area = 0.0;
        for (final u in units) {
          area += (unitW(u) + gap) * (unitH(u) + gap);
        }
        final target = math.max(math.sqrt(area * 1.8), units.map(unitW).reduce(math.max));
        var x = origin.x, y = origin.y, rowH = 0.0;
        for (final u in units) {
          final w = unitW(u);
          if (x > origin.x && x - origin.x + w > target) {
            x = origin.x;
            y += rowH + gap;
            rowH = 0;
          }
          place(u, x, y);
          x += w + gap;
          rowH = math.max(rowH, unitH(u));
        }
      }
      return at;
    }

    // The connectors that touch these items, as (node, item or null) ends:
    // an end in an item moves with it; one outside stays where it is.
    final ends = <((BoardNode, int?), (BoardNode, int?))>[];
    for (final e in board.edges) {
      final a = board.node(e.from), b = board.node(e.to);
      if (a == null || b == null) continue;
      final ia = itemOf(a.id), ib = itemOf(b.id);
      if ((ia == null && ib == null) || ia == ib) continue;
      ends.add(((a, ia), (b, ib)));
    }

    // A layout's cost: connector length, plus a penalty for each crossing.
    const crossingCost = 400.0;
    double cost(List<(double, double)> at) {
      (double, double) point((BoardNode, int?) end) {
        final (n, i) = end;
        var x = n.x + n.w / 2, y = n.y + n.h / 2;
        if (i != null) {
          x += at[i].$1 - items[i].x;
          y += at[i].$2 - items[i].y;
        }
        return (x, y);
      }

      final segs = [for (final (a, b) in ends) (point(a), point(b))];
      var total = 0.0;
      for (final ((x1, y1), (x2, y2)) in segs) {
        total += math.sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1));
      }
      for (var p = 0; p < segs.length; p++) {
        for (var q = p + 1; q < segs.length; q++) {
          if (_crosses(segs[p], segs[q])) total += crossingCost;
        }
      }
      return total;
    }

    // From that order or the one they are in now, whichever costs less
    // (so a layout already good stays), better orders: swap any two while
    // that lowers the cost.
    var bestAt = layout(order);
    var best = cost(bestAt);
    // The order they are in now: as columns fill (column by column, down
    // each) or as rows do.
    final now = [for (final i in reading) if (!isSatellite.contains(i)) i];
    if (!rows) {
      now.sort((a, b) => items[a].x.compareTo(items[b].x));
      final columns = <List<int>>[];
      for (final i in now) {
        if (columns.isNotEmpty && (items[i].x - items[columns.last.first].x).abs() < 60) {
          columns.last.add(i);
        } else {
          columns.add([i]);
        }
      }
      now
        ..clear()
        ..addAll([for (final c in columns) ...c..sort((a, b) => items[a].y.compareTo(items[b].y))]);
    }
    final current = now;
    final currentAt = layout(current);
    if (cost(currentAt) <= best) {
      best = cost(currentAt);
      bestAt = currentAt;
      order
        ..clear()
        ..addAll(current);
    }
    for (var pass = 0; pass < 6; pass++) {
      var improved = false;
      for (var a = 0; a < order.length; a++) {
        for (var b = a + 1; b < order.length; b++) {
          final next = [...order];
          final t = next[a];
          next[a] = next[b];
          next[b] = t;
          final at = layout(next);
          final c = cost(at);
          if (c < best - 1) {
            best = c;
            bestAt = at;
            order
              ..clear()
              ..addAll(next);
            improved = true;
          }
        }
      }
      if (!improved) break;
    }
    for (var i = 0; i < items.length; i++) {
      final n = items[i];
      _moveWithContents(board, n, bestAt[i].$1 - n.x, bestAt[i].$2 - n.y);
    }
  }

  /// Whether segments [s] and [t] cross (sharing an end does not count).
  static bool _crosses(((double, double), (double, double)) s, ((double, double), (double, double)) t) {
    final (a, b) = s;
    final (c, d) = t;
    if (a == c || a == d || b == c || b == d) return false;
    bool ccw((double, double) p, (double, double) q, (double, double) r) =>
        (r.$2 - p.$2) * (q.$1 - p.$1) > (q.$2 - p.$2) * (r.$1 - p.$1);
    return ccw(a, c, d) != ccw(b, c, d) && ccw(a, b, c) != ccw(a, b, d);
  }

  /// Moves apart those of [units] that overlap, [gap] clear, and leaves
  /// the rest where they are, so a careful layout (a diagram) keeps its
  /// shape. From the top left, a unit that overlaps one already placed
  /// moves right or down, whichever crosses the smaller overlap, until it
  /// overlaps none. Two frames closer than half of [gap] count as
  /// overlapping: edge to edge, they read as one.
  void _separate(List<BoardNode> units, double gap, void Function(BoardNode, double, double) move) {
    if (units.length < 2) return;
    final order = [...units]..sort((a, b) => a.y != b.y ? a.y.compareTo(b.y) : a.x.compareTo(b.x));
    final placed = <BoardNode>[];
    for (final n in order) {
      for (var tries = 0; tries < 4 * units.length; tries++) {
        double margin(BoardNode p) =>
            n.type == BoardNodeType.frame && p.type == BoardNodeType.frame ? gap / 2 : 0;
        final hit = placed.where((p) {
          final m = margin(p);
          return n.x < p.x + p.w + m && p.x < n.x + n.w + m && n.y < p.y + p.h + m && p.y < n.y + n.h + m;
        }).firstOrNull;
        if (hit == null) break;
        final m = margin(hit);
        final across = math.min(n.x + n.w, hit.x + hit.w) + m - math.max(n.x, hit.x);
        final down = math.min(n.y + n.h, hit.y + hit.h) + m - math.max(n.y, hit.y);
        if (across < down) {
          move(n, hit.x + hit.w + gap - n.x, 0);
        } else {
          move(n, 0, hit.y + hit.h + gap - n.y);
        }
      }
      placed.add(n);
    }
  }




  /// Of [nodes], those not held by a frame that is itself among them.
  List<BoardNode> _topLevel(Board board, List<BoardNode> nodes) {
    final held = {
      for (final f in nodes)
        if (f.type == BoardNodeType.frame) ...board.inside(f).map((n) => n.id),
    };
    return [
      for (final n in nodes)
        if (!held.contains(n.id)) n,
    ];
  }

  void _moveWithContents(Board board, BoardNode n, double dx, double dy) {
    if (dx == 0 && dy == 0) return;
    final carried = n.type == BoardNodeType.frame ? board.inside(n) : const <BoardNode>[];
    for (final m in [n, ...carried]) {
      m
        ..x = (m.x + dx).roundToDouble()
        ..y = (m.y + dy).roundToDouble();
    }
  }

  /// Columns for a grid of [units] about as wide as it is tall.
  int _squareColumns(List<BoardNode> units) {
    var w = 0.0, h = 0.0;
    for (final n in units) {
      w += n.w;
      h += n.h;
    }
    return math.sqrt(units.length * h / w).ceil().clamp(1, units.length);
  }

  ({double left, double top, double right, double bottom}) _bounds(List<BoardNode> nodes) {
    var left = double.infinity, top = double.infinity;
    var right = double.negativeInfinity, bottom = double.negativeInfinity;
    for (final n in nodes) {
      if (n.x < left) left = n.x;
      if (n.y < top) top = n.y;
      if (n.x + n.w > right) right = n.x + n.w;
      if (n.y + n.h > bottom) bottom = n.y + n.h;
    }
    return (left: left, top: top, right: right, bottom: bottom);
  }

  /// Drags block [blockIndex] (a heading takes its section) of the document
  /// on card [nodeId] out onto board [boardId]: it becomes its own document
  /// (see [promote]; the source keeps a link where it was), linked to the
  /// source by an `expands` relation. Its card goes at ([x], [y]), connected
  /// to the source card.
  ({Artifact document, BoardNode node}) promoteOntoBoard(
    String boardId,
    String nodeId, {
    required int blockIndex,
    required double x,
    required double y,
  }) {
    final source = readBoard(boardId).node(nodeId);
    final src = source?.artifact == null ? null : artifact(source!.artifact!);
    if (src == null || src.kind != ArtifactKind.document) {
      throw ProjectException('Only blocks of a document card can be dragged out');
    }
    final child = promote(src.id, blockIndex: blockIndex, asLink: true);
    final relation = link(Endpoint(child.id), Endpoint(src.id), type: 'expands');
    final node = placeOnBoard(boardId, [
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: child.id, x: x, y: y, w: 280, h: 180),
    ]).single;
    connectOnBoard(boardId, node.id, nodeId, relationId: relation.id);
    return (document: child, node: node);
  }

  /// Removes nodes and/or edges. Removing a node removes its edges but
  /// keeps their relations. Removing an edge itself deletes its relation
  /// too, unless another connector on this board still draws it. With
  /// [closeGaps], a card taken out of a frame leaves no hole there
  /// ([Board.closeGaps]).
  void removeFromBoard(String boardId, List<String> ids, {bool closeGaps = false}) {
    final board = readBoard(boardId);
    final targets = ids.toSet();
    final holes = <String, List<Box>>{};
    if (closeGaps) {
      for (final id in targets) {
        final n = board.node(id);
        final f = board.frameOf(id);
        if (n == null || f == null || n.type != BoardNodeType.artifact || targets.contains(f.id)) continue;
        (holes[f.id] ??= []).add(Board.boxOf(n));
      }
    }
    // What a removed frame held stays, in the frame around it if any.
    for (final id in targets) {
      final f = board.node(id);
      if (f == null || f.type != BoardNodeType.frame) continue;
      var parent = board.frameOf(id);
      while (parent != null && targets.contains(parent.id)) {
        parent = board.frameOf(parent.id);
      }
      parent?.members!.addAll(f.members ?? const []);
    }
    final removedEdges = [
      ...board.edges.where((e) => targets.contains(e.id)),
    ];
    board.edges.removeWhere(removedEdges.contains);
    // Drawn lines keep a removed node's end as a free point.
    removedEdges.addAll(board.dropEnds({for (final n in board.nodes) if (targets.contains(n.id)) n.id}));
    board.nodes.removeWhere((n) => targets.contains(n.id));
    board.pruneFrames();
    for (final MapEntry(key: f, value: h) in holes.entries) {
      if (board.node(f) case final frame?) board.closeGaps(frame, h);
    }
    final stillUsed = {for (final e in board.edges) ?e.relation};
    // Deleting a connector deletes its relation; taking a card off the
    // board takes its connectors away but keeps the relations.
    for (final e in removedEdges) {
      final r = e.relation;
      if (r != null && targets.contains(e.id) && !stillUsed.contains(r) && relation(r) != null) {
        unlink(r);
      }
    }
    writeBoard(boardId, board);
  }

  // --------------------------------------------------------------- kanban

  /// The Kanban [id] as it is shown: plain columns as stored, tied columns
  /// filled with the documents carrying their tag (within the scope), in
  /// their saved order with newcomers at the bottom. A document placed in a
  /// plain column by hand stays there; one carrying the tags of several tied
  /// columns shows in the leftmost.
  Kanban readKanban(String id) {
    final k = _readKanbanFile(require(id));
    final claimed = <String>{
      for (final c in k.columns)
        if (!c.isTied) ...c.cards,
    };
    for (final c in k.columns.where((c) => c.isTied)) {
      final members = {
        for (final a in artifacts)
          if (carries(a, c.field!, c.value!) && !claimed.contains(a.id) && _onKanban(k, id, a)) a.id: a,
      };
      final ordered = [
        for (final card in c.cards)
          if (members.remove(card) != null) card,
        ...(members.values.toList()..sort((x, y) => x.created.compareTo(y.created))).map(
          (a) => a.id,
        ),
      ];
      c.cards
        ..clear()
        ..addAll(ordered);
      claimed.addAll(ordered);
    }
    return k;
  }

  /// Whether [a] can be pulled into the tied columns of Kanban [kanbanId].
  bool _onKanban(Kanban k, String kanbanId, Artifact a) {
    if (a.kind == ArtifactKind.folder || a.id == kanbanId) return false;
    if (!k.scope.fits(a)) return false;
    if (k.scope.folder case final f?) {
      if (!ancestors(a.id).any((x) => x.id == f)) return false;
    }
    return true;
  }

  Kanban _readKanbanFile(Artifact a) {
    if (a.kind != ArtifactKind.kanban || a.file == null) {
      throw ProjectException('"${a.title}" is not a Kanban board');
    }
    final file = File(p.join(root, a.file!));
    if (!file.existsSync()) return Kanban();
    return Kanban.fromJson((jsonDecode(file.readAsStringSync()) as Map).cast());
  }

  Kanban _kanbanFrom(KanbanTemplate template, String? folder) {
    String col() => 'c${newId(5)}';
    return switch (template) {
      KanbanTemplate.priority => Kanban(
        columns: [
          for (final title in Kanban.defaultColumns) KanbanColumn(id: col(), title: title),
        ],
      ),
      KanbanTemplate.questions => Kanban(
        scope: KanbanScope(folder: folder, types: const [ProjectSchema.question]),
        columns: [
          for (final s in ProjectSchema.builtInTypes[ProjectSchema.question]!.statuses)
            KanbanColumn(id: col(), title: s.name, field: 'status', value: s.value),
        ],
      ),
      KanbanTemplate.empty => Kanban(columns: [KanbanColumn(id: col(), title: 'To sort')]),
    };
  }

  void writeKanban(String id, Kanban kanban) {
    final a = require(id);
    if (a.kind != ArtifactKind.kanban) {
      throw ProjectException('"${a.title}" is not a Kanban board');
    }
    a.file ??= 'boards/${a.id}.kanban.json';
    _journalled(p.join(root, a.file!), _prettyJson.convert(kanban.toJson()));
    _saveArtifact(a);
  }

  /// Puts [artifactId] in [column] (id or title; the first column when
  /// null) at [index] (the end when null), moving it if it is already on
  /// the board. Into a column tied to a tag, it gains that tag (and the
  /// scope's) and loses the tags of the board's other tag columns; into one
  /// tied to a status, type or field, it takes that value (a status by one
  /// of its type's transitions; for a several-choices field, in place of
  /// the other columns' values).
  Kanban placeOnKanban(
    String kanbanId,
    String artifactId, {
    String? column,
    int? index,
  }) {
    final kanban = readKanban(kanbanId);
    if (artifactId == kanbanId) {
      throw ProjectException('A Kanban cannot contain itself');
    }
    final a = require(artifactId);
    if (kanban.columns.isEmpty) {
      kanban.columns.add(
        KanbanColumn(id: 'c${newId(5)}', title: Kanban.defaultColumns.first),
      );
    }
    final target = column == null
        ? kanban.columns.first
        : kanban.column(column) ??
              (throw ProjectException('No column "$column" on this Kanban'));
    if (target.isTied) {
      if (a.kind == ArtifactKind.folder) {
        throw ProjectException('Folders can\'t go in a column tied to ${target.tie}');
      }
      if (kanban.scope.folder case final f?
          when !ancestors(a.id).any((x) => x.id == f)) {
        throw ProjectException(
          '"${a.title}" is outside "${artifact(f)?.title ?? f}", the folder this Kanban shows',
        );
      }
      _takeTie(kanban, target, a);
    }
    final from = kanban.columnOf(artifactId);
    var at = index ?? target.cards.length;
    if (from != null) {
      final old = from.cards.indexOf(artifactId);
      from.cards.removeAt(old);
      if (identical(from, target) && old < at) at--;
    }
    target.cards.insert(at.clamp(0, target.cards.length), artifactId);
    writeKanban(kanbanId, kanban);
    return kanban;
  }

  /// [a] takes the value [column] is tied to (see [placeOnKanban]).
  void _takeTie(Kanban kanban, KanbanColumn column, Artifact a) {
    final field = column.field!, value = column.value!;
    if (carries(a, field, value) && field != 'tags') return;
    switch (field) {
      case 'tags':
        final others = kanban.columnTags.toSet()..remove(value);
        final tags = [
          for (final t in a.tags)
            if (!others.contains(t)) t,
          if (!a.hasTag(value)) value,
          // In a scope of tags, it keeps one of them.
          if (kanban.scope.tags.isNotEmpty && !kanban.scope.tags.any(a.hasTag)) kanban.scope.tags.first,
        ];
        if (tags.length != a.tags.length || !tags.every(a.tags.contains)) {
          a.tags = tags;
          _saveArtifact(a);
        }
      case 'type':
        setFields(a.id, type: value);
      case 'status':
        // Its own type's status. A plain document takes the type of the
        // Kanban's that has this status, when only one has it.
        final fits = [
          for (final t in kanban.scope.types)
            if (_schema.type(t)?.status(value) != null) t,
        ];
        a.type == null && fits.length == 1 ? setFields(a.id, type: fits.single, status: value) : setStatus(a.id, value);
      default:
        final def = _schema.fields[field];
        if (def?.kind == FieldKind.choices) {
          final others = {
            for (final c in kanban.columns)
              if (c.field == field && c.value != value) c.value,
          };
          final now = [
            for (final v in (a.fields[field] as List? ?? const [])) '$v',
          ]..removeWhere(others.contains);
          setFields(a.id, values: {field: [...now, value]});
        } else {
          setFields(a.id, values: {field: def?.kind == FieldKind.number ? num.tryParse(value) ?? value : value});
        }
    }
  }

  /// Takes [artifactId] off the Kanban. A card in a tied column only leaves
  /// by losing the board's column values, so tags and field values are
  /// removed; one in a column tied to a status or type can't leave this
  /// way.
  Kanban removeFromKanban(String kanbanId, String artifactId) {
    final kanban = readKanban(kanbanId);
    if (kanban.columns.firstWhere((c) => c.cards.contains(artifactId), orElse: () => KanbanColumn(id: '', title: ''))
        case final c when c.field == 'status' || c.field == 'type') {
      throw ProjectException('It shows here for its ${c.field}: change that to take it off');
    }
    for (final c in kanban.columns) {
      c.cards.remove(artifactId);
    }
    final a = require(artifactId);
    for (final c in kanban.columns.where((c) => c.isTied && c.field != 'tags')) {
      final v = a.fields[c.field];
      if (v is List && v.contains(c.value)) {
        setFields(a.id, values: {c.field!: [...v]..remove(c.value)});
      } else if (v != null && '$v' == c.value) {
        setFields(a.id, values: {c.field!: null});
      }
    }
    final columnTags = kanban.columnTags.toSet();
    if (a.tags.any(columnTags.contains)) {
      a.tags = [
        for (final t in a.tags)
          if (!columnTags.contains(t)) t,
      ];
      _saveArtifact(a);
    }
    writeKanban(kanbanId, kanban);
    return kanban;
  }

  /// Replaces the column list. Existing columns are matched by id (or
  /// title). Nothing on the board disappears:
  /// - tying a plain column to a tag tags its cards (to a status or field
  ///   value, gives them that value);
  /// - untying a column keeps its current cards, by hand;
  /// - cards of a dropped plain column move to the first plain column left
  ///   (documents of a dropped tied column just keep their tag).
  Kanban setKanbanColumns(String kanbanId, List<KanbanColumnSpec> columns) {
    if (columns.isEmpty) {
      throw ProjectException('A Kanban needs at least one column');
    }
    final ties = <String>{};
    for (final spec in columns) {
      if (_tie(spec.tag) case (final f, final v) when !ties.add('$f:$v')) {
        throw ProjectException('Two columns can\'t both show ${f == 'tags' ? 'tag $v' : '$f $v'}');
      }
    }
    final kanban = readKanban(kanbanId);
    final next = <KanbanColumn>[];
    final used = <KanbanColumn>{};
    for (final spec in columns) {
      final tie = _tie(spec.tag);
      final existing =
          (spec.id == null ? null : kanban.column(spec.id!)) ??
          kanban.column(spec.title);
      if (existing != null && used.add(existing)) {
        existing.title = spec.title.trim().isEmpty
            ? existing.title
            : spec.title.trim();
        if (tie != null && !existing.isTied) {
          final tied = KanbanColumn(id: '', title: '', field: tie.$1, value: tie.$2);
          for (final id in existing.cards) {
            final a = artifact(id);
            if (a != null && a.kind != ArtifactKind.folder) _takeTie(kanban, tied, a);
          }
        }
        existing
          ..field = tie?.$1
          ..value = tie?.$2;
        next.add(existing);
      } else {
        next.add(
          KanbanColumn(
            id: 'c${newId(5)}',
            title: spec.title.trim().isEmpty ? 'Untitled' : spec.title.trim(),
            field: tie?.$1,
            value: tie?.$2,
          ),
        );
      }
    }
    final plain = next.where((c) => !c.isTied).firstOrNull;
    for (final dropped in kanban.columns.where((c) => !used.contains(c) && !c.isTied)) {
      plain?.cards.addAll(
        dropped.cards.where((id) => !next.any((c) => c.cards.contains(id))),
      );
    }
    kanban.columns
      ..clear()
      ..addAll(next);
    writeKanban(kanbanId, kanban);
    return readKanban(kanbanId);
  }

  /// Sets what the Kanban's tied columns draw from: documents inside
  /// [folder] (a folder id), tagged [tag], of [type]. Null means no limit.
  Kanban setKanbanScope(String kanbanId, {String? folder, List<String> tags = const [], List<String> types = const []}) {
    _requireFolder(folder);
    for (final type in types) {
      if (_schema.type(type) == null) throw ProjectException('There is no template "$type". Templates: ${_schema.types.keys.join(', ')}');
    }
    final kanban = readKanban(kanbanId);
    kanban.scope = KanbanScope(
      folder: folder,
      tags: {for (final t in tags.map(normalizeTag)) if (t.isNotEmpty) t}.toList(),
      types: types.toSet().toList(),
    );
    writeKanban(kanbanId, kanban);
    return readKanban(kanbanId);
  }

  /// A column tie as written in a [KanbanColumnSpec]: `status:open`,
  /// `type:idea` or `<field>:<value>` for those, anything else a tag.
  (String, String)? _tie(String? spec) {
    if (spec == null || spec.trim().isEmpty) return null;
    final i = spec.indexOf(':');
    if (i > 0) {
      final field = spec.substring(0, i).trim(), value = spec.substring(i + 1).trim();
      if (field == 'status' || field == 'type' || _schema.fields.containsKey(field)) {
        if (value.isEmpty) throw ProjectException('"$spec" needs a value after the colon');
        if (_schema.fields[field] case final f? when !f.isChoice && f.kind != FieldKind.checkbox) {
          throw ProjectException('Columns can only show a choice field: ${f.name} is ${f.kind.name}');
        }
        return (field, value);
      }
    }
    final tag = normalizeTag(spec);
    return tag.isEmpty ? null : ('tags', tag);
  }

  // ------------------------------------------------------------- internals

  Block _findBlock(
    MarkdownDoc doc,
    Artifact a, {
    String? anchor,
    String? heading,
    String? snippet,
    int? blockIndex,
  }) {
    final Block? block;
    final String what;
    if (blockIndex != null) {
      block = blockIndex >= 0 && blockIndex < doc.blocks.length
          ? doc.blocks[blockIndex]
          : null;
      what = 'index $blockIndex';
    } else if (anchor != null) {
      block = doc.blockByAnchor(anchor.replaceFirst('^', ''));
      what = 'anchor ^$anchor';
    } else if (heading != null) {
      block = doc.headingNamed(heading);
      what = 'heading "$heading"';
    } else if (snippet != null) {
      block = doc.blockContaining(snippet);
      what = 'text "$snippet"';
    } else {
      throw ProjectException('Give an anchor, a heading or a text snippet');
    }
    return block ??
        (throw ProjectException('No block with $what in "${a.title}"'));
  }

  void _checkEndpoint(Endpoint e) {
    final a = require(e.artifact);
    if (e.anchor != null &&
        MarkdownDoc(a.body).blockByAnchor(e.anchor!) == null) {
      throw ProjectException('No block ^${e.anchor} in "${a.title}"');
    }
  }

  void _retarget(
    String from,
    String to,
    Set<String> anchors,
    String? droppedAnchor,
  ) {
    if (anchors.isEmpty) return;
    Endpoint move(Endpoint e) =>
        e.artifact == from && e.anchor != null && anchors.contains(e.anchor)
        ? Endpoint(to, e.anchor == droppedAnchor ? null : e.anchor)
        : e;

    for (final r in relations.toList()) {
      final f = move(r.from);
      final t = move(r.to);
      if (!identical(f, r.from) || !identical(t, r.to)) {
        r
          ..from = f
          ..to = t;
        _saveRelation(r);
      }
    }
    for (final t in threads.toList()) {
      if (t.artifact == from &&
          t.anchor != null &&
          anchors.contains(t.anchor)) {
        t
          ..artifact = to
          ..anchor = t.anchor == droppedAnchor ? null : t.anchor;
        _saveThread(t);
      }
    }
    final pattern = RegExp(
      '\\[\\[${RegExp.escape(from)}#\\^?(${anchors.map(RegExp.escape).join('|')})(?=[|\\]])',
    );
    for (final a in artifacts.toList()) {
      if (!pattern.hasMatch(a.body)) continue;
      a.body = a.body.replaceAllMapped(
        pattern,
        (m) => m.group(1) == droppedAnchor ? '[[$to' : '[[$to#^${m.group(1)}',
      );
      _saveArtifact(a);
    }
  }

  double _nextOrder(String? parent) {
    final siblings = children(parent);
    return siblings.isEmpty ? 1 : siblings.last.order + 1;
  }

  String _freshArtifactId() => _freshId(_items.values);

  String _freshId(Map<String, Object?> existing) {
    var id = newId();
    while (existing.containsKey(id)) {
      id = newId();
    }
    return id;
  }

  void _saveArtifact(Artifact a, {bool touch = true}) {
    if (touch) a.updated = nowIso();
    _items.put(
      a,
      p.join(_items.dir, '${slugify(a.title)}--${a.id}.md'),
      serializeArtifact(a),
    );
  }

  void _saveRelation(Relation r) => _relations.put(
    r,
    p.join(_relations.dir, '${r.id}.json'),
    _prettyJson.convert(r.toJson()),
  );

  void _saveThread(CommentThread t) => _threads.put(
    t,
    p.join(_threads.dir, '${t.id}.json'),
    _prettyJson.convert(t.toJson()),
  );

  void _writeBoardFile(String relative, Board board) =>
      _journalled(p.join(root, relative), _prettyJson.convert(board.toJson()));

  void _journalled(String path, String content) {
    _journal.remember(path);
    _atomicWrite(path, content);
  }
}

const _prettyJson = JsonEncoder.withIndent('  ');

int _treeOrder(Artifact a, Artifact b) {
  final c = a.order.compareTo(b.order);
  return c != 0 ? c : a.title.compareTo(b.title);
}

String _freshKey(Set<String> taken, String prefix) {
  var key = '$prefix${newId(5)}';
  while (taken.contains(key)) {
    key = '$prefix${newId(5)}';
  }
  return key;
}

String _clip(String s, int max) =>
    s.length <= max ? s : '${s.substring(0, max - 1)}…';

String _deriveTitle(String blockText) {
  final text = stripAnchor(blockText.split('\n').first)
      .replaceFirst(RegExp(r'^\s*(?:[-*+]|\d{1,9}[.)]|>)\s*'), '');
  final bold = RegExp(r'\*\*(.+?)\*\*').firstMatch(text);
  if (bold != null) return bold.group(1)!.trim();
  final words = text
      .replaceAll(RegExp(r'[*_`#\[\]]'), '')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .take(8)
      .join(' ');
  return words.isEmpty ? 'Untitled' : words;
}

/// Turns a list item into plain lines: drops the marker and dedents the
/// continuation lines by the marker's width.
List<String> _unlist(List<String> lines) {
  final m = RegExp(r'^(\s*(?:[-*+]|\d{1,9}[.)])\s+)').firstMatch(lines.first);
  if (m == null) return lines;
  final width = m.group(1)!.length;
  return [
    lines.first.substring(width),
    for (final l in lines.skip(1))
      l.length - l.trimLeft().length >= width
          ? l.substring(width)
          : l.trimLeft(),
  ];
}

List<String> _trimBlankLines(List<String> lines) {
  var start = 0;
  var end = lines.length;
  while (start < end && lines[start].trim().isEmpty) {
    start++;
  }
  while (end > start && lines[end - 1].trim().isEmpty) {
    end--;
  }
  return lines.sublist(start, end);
}

void _atomicWrite(String path, String content) {
  Directory(p.dirname(path)).createSync(recursive: true);
  final tmp = File('$path.tmp-${newId(6)}');
  tmp.writeAsStringSync(content, flush: true);
  tmp.renameSync(path);
}

/// An id-keyed collection backed by one file per entry, reloaded
/// incrementally by mtime and size.
class _Store<T> {
  _Store(this.dir, this.extension, this.parse, this.idOf, this.journal);

  final String dir;
  final String extension;
  final T Function(String text) parse;
  final String Function(T value) idOf;
  final Journal journal;

  final values = <String, T>{};
  final pathOf = <String, String>{};
  final _idAt = <String, String>{};
  final _stamp = <String, String>{};

  Set<String> refresh(List<Problem> problems) {
    final changed = <String>{};
    final directory = Directory(dir);
    final files = directory.existsSync()
        ? directory
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith(extension))
              .toList()
        : const <File>[];
    final seen = {for (final f in files) f.path};

    // Removals first: a file renamed back to an older path must not look
    // like a duplicate of the path it is replacing.
    for (final path in _stamp.keys.toList()) {
      if (seen.contains(path)) continue;
      _stamp.remove(path);
      final id = _idAt.remove(path);
      if (id != null && pathOf[id] == path) {
        values.remove(id);
        pathOf.remove(id);
        changed.add(id);
      }
    }

    for (final file in files) {
      final path = file.path;
      final stat = file.statSync();
      final stamp = '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
      if (_stamp[path] == stamp) continue;
      _stamp[path] = stamp;
      final previous = _idAt.remove(path);
      if (previous != null && pathOf[previous] == path) {
        values.remove(previous);
        pathOf.remove(previous);
        changed.add(previous);
      }
      try {
        final value = parse(file.readAsStringSync());
        final id = idOf(value);
        final other = pathOf[id];
        if (other != null && other != path) {
          problems.add(Problem(path, 'duplicate id "$id" (also in $other)'));
          // Not stamped: retried once the other copy goes away.
          _stamp.remove(path);
          continue;
        }
        values[id] = value;
        pathOf[id] = path;
        _idAt[path] = id;
        changed.add(id);
      } catch (e) {
        problems.add(Problem(path, '$e'));
      }
    }
    return changed;
  }

  void put(T value, String path, String content) {
    final id = idOf(value);
    journal.remember(path);
    _atomicWrite(path, content);
    final old = pathOf[id];
    if (old != null && old != path) {
      journal.remember(old);
      final oldFile = File(old);
      if (oldFile.existsSync()) oldFile.deleteSync();
      _stamp.remove(old);
      _idAt.remove(old);
    }
    values[id] = value;
    pathOf[id] = path;
    _idAt[path] = id;
    final stat = File(path).statSync();
    _stamp[path] = '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
  }

  void forget(String id) {
    final path = pathOf.remove(id);
    values.remove(id);
    if (path != null) {
      _stamp.remove(path);
      _idAt.remove(path);
    }
  }
}

/// [value] as a size between [min] and [max], or null to clear it.
double? _size(Object? value, double min, double max, String what) {
  if (value == null) return null;
  if (value is! num || value < min || value > max) throw ProjectException('$what is a number from $min to $max');
  return value.toDouble();
}

/// A heading tags are listed under ([Project.tagGroups]): [name], its
/// [tags] in order, and a [color] its tags take when they have none of
/// their own. It only organises the list.
class TagGroup {
  const TagGroup(this.name, this.tags, {this.color});
  final String name;
  final List<String> tags;

  /// `#rrggbb`, or null.
  final String? color;

  TagGroup withTags(List<String> tags) => TagGroup(name, tags, color: color);
}
