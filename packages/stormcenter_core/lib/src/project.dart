import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'board.dart';
import 'frontmatter.dart';
import 'ids.dart';
import 'journal.dart';
import 'kanban.dart';
import 'markdown.dart';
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

  bool get isEmpty =>
      artifacts.isEmpty && relations.isEmpty && threads.isEmpty && !tags;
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
    for (final folder in ['items', 'relations', 'comments', 'boards'])
      if (Directory(p.join(root, folder)).existsSync())
        for (final f in Directory(
          p.join(root, folder),
        ).listSync().whereType<File>())
          if (!p.basename(f.path).contains('.tmp-'))
            f.path: f.readAsBytesSync(),
    if (File(p.join(root, tagsFile)).existsSync())
      p.join(root, tagsFile): File(p.join(root, tagsFile)).readAsBytesSync(),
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
    return Project._(p.normalize(p.absolute(root)), name ?? p.basename(root))
      ..refresh();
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
    return ChangeSet()
      ..artifacts.addAll(_items.refresh(problems))
      ..relations.addAll(_relations.refresh(problems))
      ..threads.addAll(_threads.refresh(problems))
      ..tags = _refreshTags();
  }

  // ------------------------------------------------------------------ tags

  /// Tag colours, `{"version": 1, "colors": {"combat": "#d9534f"}}`. Tags
  /// without an entry get a colour derived from their name by the app.
  static const tagsFile = 'tags.json';

  Map<String, String> _tagColors = {};
  DateTime? _tagsStamp;

  /// Colours chosen for tags, as `#rrggbb`.
  Map<String, String> get tagColors => Map.unmodifiable(_tagColors);

  bool _refreshTags() {
    final file = File(p.join(root, tagsFile));
    final stamp = file.existsSync() ? file.lastModifiedSync() : null;
    if (stamp == _tagsStamp) return false;
    _tagsStamp = stamp;
    var colors = <String, String>{};
    if (stamp != null) {
      try {
        final json = jsonDecode(file.readAsStringSync()) as Map;
        colors = {
          for (final e in (json['colors'] as Map? ?? {}).entries)
            if (e.value is String && _hexColor.hasMatch(e.value as String))
              '${e.key}': e.value as String,
        };
      } catch (e) {
        // Malformed JSON, or JSON of the wrong shape: keep the defaults.
        problems.add(Problem(file.path, 'Unreadable tag colours: $e'));
      }
    }
    final changed = !_sameMap(colors, _tagColors);
    _tagColors = colors;
    return changed;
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
    _saveTags(next);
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
    if (color != null) {
      _saveTags(Map.of(_tagColors)
        ..remove(from)
        ..putIfAbsent(target, () => color));
    }
    for (final k in artifacts.where((x) => x.kind == ArtifactKind.kanban).toList()) {
      final data = _readKanbanFile(k);
      var touched = false;
      for (final c in data.columns.where((c) => c.tag == from)) {
        c.tag = target;
        touched = true;
      }
      if (data.scope.tag == from) {
        data.scope = KanbanScope(folder: data.scope.folder, tag: target);
        touched = true;
      }
      if (touched) writeKanban(k.id, data);
    }
    return changed;
  }

  void _saveTags(Map<String, String> colors) {
    final keys = colors.keys.toList()..sort();
    _journalled(
      p.join(root, tagsFile),
      _prettyJson.convert({
        'version': 1,
        'colors': {for (final k in keys) k: colors[k]},
      }),
    );
    _tagColors = colors;
    _tagsStamp = File(p.join(root, tagsFile)).lastModifiedSync();
  }

  static const _dataFolders = [
    'items',
    'files',
    'boards',
    'relations',
    'comments',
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
        // The root is watched for the tag colours only.
        return !p.equals(p.dirname(path), root) || name == tagsFile;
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

  List<SearchHit> search(
    String query, {
    ArtifactKind? kind,
    String? tag,
    int limit = 20,
  }) {
    final terms = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    final hits = <SearchHit>[];
    for (final a in artifacts) {
      if (kind != null && a.kind != kind) continue;
      if (tag != null && !a.tags.contains(tag)) continue;
      if (terms.isEmpty) {
        hits.add(SearchHit(a, 0, null, null));
        continue;
      }
      final title = a.title.toLowerCase();
      final body = a.body.toLowerCase();
      if (!terms.every(
        (t) => title.contains(t) || body.contains(t) || a.tags.contains(t),
      )) {
        continue;
      }
      var score = 0;
      for (final t in terms) {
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
        final count = terms.where(text.contains).length;
        if (count > best) {
          best = count;
          snippet = _clip(stripAnchor(doc.blockText(b)).trim(), 240);
          anchor = b.anchor;
        }
      }
      hits.add(SearchHit(a, score, snippet, anchor));
    }
    hits.sort((x, y) => y.score.compareTo(x.score));
    return hits.take(limit).toList();
  }

  // ------------------------------------------------------------- artifacts

  Artifact createArtifact({
    required String title,
    ArtifactKind kind = ArtifactKind.document,
    String? parent,
    String body = '',
    List<String>? tags,
    double? order,
    KanbanTemplate kanbanTemplate = KanbanTemplate.priority,
  }) {
    _requireFolder(parent);
    if (kind.hasFilePayload) {
      throw ProjectException('Use importFile to create ${kind.name} artifacts');
    }
    final now = nowIso();
    final a = Artifact(
      id: _freshArtifactId(),
      title: title.trim().isEmpty ? 'Untitled' : title.trim(),
      kind: kind,
      parent: parent,
      order: order ?? _nextOrder(parent),
      tags: tags,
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
    if (kind == ArtifactKind.document) {
      var body = source.readAsStringSync();
      body = body.replaceFirst(
        RegExp(r'^---\r?\n[\s\S]*?\r?\n---[ \t]*\r?\n'),
        '',
      );
      return createArtifact(title: name, parent: parent, body: body);
    }
    final now = nowIso();
    final id = _freshArtifactId();
    final file = 'files/$id${ext.toLowerCase()}';
    Directory(p.join(root, 'files')).createSync(recursive: true);
    _journal.remember(p.join(root, file));
    source.copySync(p.join(root, file));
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
  }) {
    final a = require(id);
    if (title != null && title.trim().isNotEmpty) a.title = title.trim();
    if (body != null) a.body = body;
    if (tags != null) a.tags = tags;
    _saveArtifact(a);
    return a;
  }

  /// Replaces [oldText] with [newText] in the body; [oldText] must occur
  /// exactly once.
  Artifact editBody(String id, String oldText, String newText) {
    final a = require(id);
    final count = oldText.isEmpty ? 0 : oldText.allMatches(a.body).length;
    if (count != 1) {
      throw ProjectException(
        count == 0
            ? 'Text to replace not found in "${a.title}"'
            : 'Text to replace occurs $count times in "${a.title}"; include more context',
      );
    }
    a.body = a.body.replaceFirst(oldText, newText);
    _saveArtifact(a);
    return a;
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

    void toTrash(String absolute) {
      final file = File(absolute);
      if (!file.existsSync()) return;
      final target = p.join(trash, p.relative(absolute, from: root));
      Directory(p.dirname(target)).createSync(recursive: true);
      _journal.rememberMove(absolute, target);
      file.renameSync(target);
    }

    for (final x in doomed) {
      if (x.file != null) toTrash(p.join(root, x.file!));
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
    for (final board in artifacts.where((x) => x.kind == ArtifactKind.board)) {
      final data = readBoard(board.id);
      final gone = {
        for (final n in data.nodes)
          if (n.artifact != null && ids.contains(n.artifact)) n.id,
      };
      if (gone.isEmpty) continue;
      data.nodes.removeWhere((n) => gone.contains(n.id));
      data.edges.removeWhere(
        (e) => gone.contains(e.from) || gone.contains(e.to),
      );
      writeBoard(board.id, data);
    }
    for (final k in artifacts.where((x) => x.kind == ArtifactKind.kanban)) {
      final data = readKanban(k.id);
      var changed = false;
      for (final c in data.columns) {
        final before = c.cards.length;
        c.cards.removeWhere(ids.contains);
        changed |= c.cards.length != before;
      }
      if (ids.contains(data.scope.folder)) {
        data.scope = KanbanScope(tag: data.scope.tag);
        changed = true;
      }
      if (changed) writeKanban(k.id, data);
    }
    final dangling = [
      for (final x in artifacts)
        if (extractLinks(x.body).any((l) => ids.contains(l.target))) x.id,
    ];
    return (removed: ids.toList(), danglingIn: dangling);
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

  Relation updateRelation(String relationId, {String? type, String? note}) {
    final r =
        relation(relationId) ??
        (throw ProjectException('No relation with id "$relationId"'));
    if (type != null && type.trim().isNotEmpty) r.type = type.trim();
    if (note != null) r.note = note.trim().isEmpty ? null : note.trim();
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
  }

  // ------------------------------------------------------------- questions

  /// Relation type from a question to what it is about.
  static const questionsRelation = 'questions';

  /// Relation type from an answer to the question it answers.
  static const answersRelation = 'answers';

  /// Creates a document tagged `question` titled [question], in [parent]
  /// (a folder, or the top level), linked `questions` to [about] when given.
  /// [details] becomes its body.
  Artifact ask(
    String question, {
    Endpoint? about,
    String details = '',
    String? parent,
  }) {
    if (about != null) _checkEndpoint(about);
    final text = details.trim();
    final q = createArtifact(
      title: question,
      parent: parent,
      tags: [BuiltInTag.question],
      body: text.isEmpty ? '' : '$text\n',
    );
    if (about != null) link(Endpoint(q.id), about, type: questionsRelation);
    return q;
  }

  /// Marks [questionId] answered: `question` becomes `answered`. [text] is
  /// written into the question under an `## Answer` heading; [by] is a
  /// document linked to it as its answer. Either, both or neither (when it
  /// was answered elsewhere).
  Artifact answer(String questionId, {String? text, String? by}) {
    final q = require(questionId);
    if (by != null) {
      require(by);
      if (by == questionId) {
        throw ProjectException('A question cannot answer itself');
      }
      final already = relations.any(
        (r) =>
            r.type == answersRelation &&
            r.from.artifact == by &&
            r.to.artifact == questionId,
      );
      if (!already) {
        link(Endpoint(by), Endpoint(questionId), type: answersRelation);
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
    q.tags = [
      for (final t in q.tags)
        if (t != BuiltInTag.question) t,
      if (!q.hasTag(BuiltInTag.answered)) BuiltInTag.answered,
    ];
    _saveArtifact(q);
    return q;
  }

  /// Opens [questionId] again: `answered` becomes `question`. Its answers
  /// stay linked.
  Artifact reopen(String questionId) {
    final q = require(questionId);
    q.tags = [
      for (final t in q.tags)
        if (t != BuiltInTag.answered) t,
      if (!q.hasTag(BuiltInTag.question)) BuiltInTag.question,
    ];
    _saveArtifact(q);
    return q;
  }

  /// Questions (open or answered) linked as being about [id], newest first.
  List<Artifact> questionsAbout(String id) => _linkedFrom(
    id,
    questionsRelation,
    (a) => a.hasTag(BuiltInTag.question) || a.hasTag(BuiltInTag.answered),
  );

  /// Documents linked as answering [questionId], oldest first.
  List<Artifact> answersTo(String questionId) =>
      _linkedFrom(questionId, answersRelation, (_) => true).reversed.toList();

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
    }
    var right = 0.0;
    var top = 0.0;
    if (board.nodes.isNotEmpty) {
      right =
          board.nodes.map((n) => n.x + n.w).reduce((a, b) => a > b ? a : b) +
          80;
      top = board.nodes.map((n) => n.y).reduce((a, b) => a < b ? a : b);
    }
    var auto = 0;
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
        color: n.color,
        view: n.view,
      );
      if (n.x.isNaN || n.y.isNaN) {
        node
          ..x = right + (auto % 4) * 360
          ..y = top + (auto ~/ 4) * 280;
        auto++;
      }
      taken.add(node.id);
      board.nodes.add(node);
      placed.add(node);
    }
    writeBoard(boardId, board);
    return placed;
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
    if (relationId == null &&
        from.artifact != null &&
        to.artifact != null &&
        (asRelation || relationType != null)) {
      relationId = link(
        Endpoint(from.artifact!),
        Endpoint(to.artifact!),
        type: relationType ?? 'related',
        note: label,
      ).id;
    }
    final edge = BoardEdge(
      id: _freshKey({for (final e in board.edges) e.id}, 'e'),
      from: fromNode,
      to: toNode,
      label: label,
      relation: relationId,
    );
    board.edges.add(edge);
    writeBoard(boardId, board);
    return edge;
  }

  /// Applies partial updates (`x`, `y`, `w`, `h`, `text`, `color`, `shape`)
  /// to existing nodes.
  void updateBoardNodes(String boardId, List<Map<String, Object?>> updates) {
    final board = readBoard(boardId);
    for (final u in updates) {
      final id = u['id'] as String?;
      final node = id == null ? null : board.node(id);
      if (node == null) throw ProjectException('No node "$id" on this board');
      if (u['x'] is num) node.x = (u['x'] as num).toDouble();
      if (u['y'] is num) node.y = (u['y'] as num).toDouble();
      if (u['w'] is num) node.w = (u['w'] as num).toDouble();
      if (u['h'] is num) node.h = (u['h'] as num).toDouble();
      if (u.containsKey('text')) node.text = u['text'] as String?;
      if (u.containsKey('color')) node.color = u['color'] as String?;
      if (u.containsKey('shape')) node.shape = u['shape'] as String?;
    }
    writeBoard(boardId, board);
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

  /// Removes nodes and/or edges. Removing a node removes its edges. A
  /// relation created by a removed edge is deleted too, unless another
  /// connector on this board still uses it.
  void removeFromBoard(String boardId, List<String> ids) {
    final board = readBoard(boardId);
    final targets = ids.toSet();
    final removedEdges = board.edges
        .where(
          (e) =>
              targets.contains(e.id) ||
              targets.contains(e.from) ||
              targets.contains(e.to),
        )
        .toList();
    board.nodes.removeWhere((n) => targets.contains(n.id));
    board.edges.removeWhere(removedEdges.contains);
    final stillUsed = {for (final e in board.edges) ?e.relation};
    for (final e in removedEdges) {
      final r = e.relation;
      if (r != null && !stillUsed.contains(r) && relation(r) != null) {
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
          if (a.hasTag(c.tag!) && !claimed.contains(a.id) && _onKanban(k, id, a)) a.id: a,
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
    if (k.scope.tag case final t? when !a.hasTag(t)) return false;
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
        scope: KanbanScope(folder: folder),
        columns: [
          KanbanColumn(id: col(), title: 'Open', tag: BuiltInTag.question),
          KanbanColumn(id: col(), title: 'Answered', tag: BuiltInTag.answered),
          KanbanColumn(id: col(), title: 'Decided', tag: BuiltInTag.decided),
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
  /// the board. Into a tied column, it gains that column's tag (and the
  /// scope's tag) and loses the tags of the board's other tied columns.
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
    if (target.tag case final tag?) {
      if (a.kind == ArtifactKind.folder) {
        throw ProjectException('Folders can\'t go in a column tied to #$tag');
      }
      if (kanban.scope.folder case final f?
          when !ancestors(a.id).any((x) => x.id == f)) {
        throw ProjectException(
          '"${a.title}" is outside "${artifact(f)?.title ?? f}", the folder this Kanban shows',
        );
      }
      final others = kanban.columnTags.toSet()..remove(tag);
      final tags = [
        for (final t in a.tags)
          if (!others.contains(t)) t,
        if (!a.hasTag(tag)) tag,
        if (kanban.scope.tag case final s? when !a.hasTag(s)) s,
      ];
      if (tags.length != a.tags.length || !tags.every(a.tags.contains)) {
        a.tags = tags;
        _saveArtifact(a);
      }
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

  /// Takes [artifactId] off the Kanban. A card in a tied column only leaves
  /// by losing the board's column tags, so those are removed.
  Kanban removeFromKanban(String kanbanId, String artifactId) {
    final kanban = readKanban(kanbanId);
    for (final c in kanban.columns) {
      c.cards.remove(artifactId);
    }
    final a = require(artifactId);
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
  /// - tying a plain column to a tag tags its cards;
  /// - untying a column keeps its current cards, by hand;
  /// - cards of a dropped plain column move to the first plain column left
  ///   (documents of a dropped tied column just keep their tag).
  Kanban setKanbanColumns(String kanbanId, List<KanbanColumnSpec> columns) {
    if (columns.isEmpty) {
      throw ProjectException('A Kanban needs at least one column');
    }
    final tags = <String>{};
    for (final spec in columns) {
      if (spec.tag case final t? when !tags.add(normalizeTag(t))) {
        throw ProjectException('Two columns can\'t both show #${normalizeTag(t)}');
      }
    }
    final kanban = readKanban(kanbanId);
    final next = <KanbanColumn>[];
    final used = <KanbanColumn>{};
    for (final spec in columns) {
      final tag = spec.tag == null || normalizeTag(spec.tag!).isEmpty ? null : normalizeTag(spec.tag!);
      final existing =
          (spec.id == null ? null : kanban.column(spec.id!)) ??
          kanban.column(spec.title);
      if (existing != null && used.add(existing)) {
        existing.title = spec.title.trim().isEmpty
            ? existing.title
            : spec.title.trim();
        if (tag != null && !existing.isTied) {
          for (final id in existing.cards) {
            final a = artifact(id);
            if (a != null && a.kind != ArtifactKind.folder && !a.hasTag(tag)) {
              a.tags = [...a.tags, tag];
              _saveArtifact(a);
            }
          }
        }
        existing.tag = tag;
        next.add(existing);
      } else {
        next.add(
          KanbanColumn(
            id: 'c${newId(5)}',
            title: spec.title.trim().isEmpty ? 'Untitled' : spec.title.trim(),
            tag: tag,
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
  /// [folder] (a folder id) and/or tagged [tag]. Null means no limit.
  Kanban setKanbanScope(String kanbanId, {String? folder, String? tag}) {
    _requireFolder(folder);
    final kanban = readKanban(kanbanId);
    final t = tag == null ? null : normalizeTag(tag);
    kanban.scope = KanbanScope(folder: folder, tag: t == null || t.isEmpty ? null : t);
    writeKanban(kanbanId, kanban);
    return readKanban(kanbanId);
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
