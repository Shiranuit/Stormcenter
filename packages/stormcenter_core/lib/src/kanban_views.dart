import 'dart:math' as math;

import 'ids.dart' show newId;
import 'kanban.dart';
import 'card_size.dart';
import 'kanban_view.dart';
import 'model.dart';
import 'project.dart';
import 'schema.dart';

/// Kanban views (see [KanbanView]): working one out into groups and lanes,
/// moving a card in one (which gives it the values of where it lands), and
/// keeping a Kanban's list of views.
extension KanbanViews on Project {
  /// The view shown when a Kanban has none: its columns as they are.
  static KanbanView columnsView() => KanbanView(id: '', name: 'Columns');

  /// View [idOrName] of [kanban] (null: its first, or [columnsView]).
  KanbanView viewOf(Kanban kanban, String? idOrName) {
    if (idOrName == null || idOrName.isEmpty) return kanban.views.firstOrNull ?? columnsView();
    return kanban.view(idOrName) ?? (throw ProjectException('No view "$idOrName" on this Kanban'));
  }

  /// A property's name for people: `status` is Status, a field its name.
  String propertyName(String key) => switch (key) {
    'status' => 'Status',
    'type' => 'Type',
    'tags' => 'Tags',
    'folder' => 'Folder',
    'title' => 'Title',
    'created' => 'Created',
    'updated' => 'Updated',
    _ => schema.fields[key]?.name ?? key,
  };

  /// The properties a view can group, sort or show by: built-in ones, then
  /// the project's fields.
  List<String> get viewProperties => ['status', 'type', 'tags', 'folder', ...schema.fields.keys];

  /// The values [a] has for property [key], as text: one for a status,
  /// type, folder or single field, several for tags or a multi-choice
  /// field, `true`/`false` for a checkbox, none when it has none.
  List<String> valuesOf(Artifact a, String key) {
    final raw = switch (key) {
      'status' => a.status,
      'type' => a.type,
      'tags' => a.tags,
      'folder' => a.parent,
      'title' => a.title,
      'created' => a.created,
      'updated' => a.updated,
      _ => a.fields[key],
    };
    if (schema.fields[key]?.kind == FieldKind.checkbox) return [raw == true || raw == 'true' ? 'true' : 'false'];
    return switch (raw) {
      null => const [],
      final List<Object?> l => [for (final x in l) '$x'],
      final String s when s.isEmpty => const [],
      final v => ['$v'],
    };
  }

  /// The groups property [key] makes of [cards], in order: a status's or a
  /// choice's options as the schema orders them, types likewise, tags and
  /// folders by name, other values sorted; then one for none (not for a
  /// checkbox).
  List<({String key, String title, String? color})> groupsBy(String key, Iterable<Artifact> cards, {String? type}) {
    final out = <({String key, String title, String? color})>[];
    final seen = <String>{};
    void add(String value, String title, [String? color]) {
      if (seen.add(value)) out.add((key: value, title: title, color: color));
    }

    final present = {for (final a in cards) ...valuesOf(a, key)};
    final def = schema.fields[key];
    switch (key) {
      case 'status':
        // The scope's type, else the types of the cards (all if none).
        final types = type != null
            ? [?schema.type(type)]
            : schema.types.values.where((t) => cards.any((a) => a.type == t.key)).toList();
        for (final t in types.isEmpty ? schema.types.values : types) {
          for (final s in t.statuses) {
            add(s.value, s.name, s.color);
          }
        }
      case 'type':
        for (final t in schema.types.values) {
          add(t.key, t.name, t.color);
        }
      case 'tags':
        for (final t in present.toList()..sort()) {
          add(t, '#$t', tagColors[t]);
        }
      case 'folder':
        final folders = [for (final id in present) ?artifact(id)]
          ..sort((x, y) => x.title.toLowerCase().compareTo(y.title.toLowerCase()));
        for (final f in folders) {
          add(f.id, f.title);
        }
      default:
        switch (def?.kind) {
          case FieldKind.checkbox:
            add('true', 'Checked');
            add('false', 'Not checked');
            return out;
          case FieldKind.choice || FieldKind.choices:
            for (final o in def!.options) {
              add(o.value, o.name, o.color);
            }
          case FieldKind.link:
            final targets = [for (final id in present) ?artifact(id)]
              ..sort((x, y) => x.title.toLowerCase().compareTo(y.title.toLowerCase()));
            for (final t in targets) {
              add(t.id, t.title);
            }
          default:
            break;
        }
    }
    // Values the schema doesn't list (an open field, a missing option).
    final rest = present.where((v) => !seen.contains(v)).toList()..sort(_compareText);
    for (final v in rest) {
      add(v, key == 'tags' ? '#$v' : (artifact(v)?.title ?? v));
    }
    add('', 'No ${propertyName(key).toLowerCase()}');
    return out;
  }

  /// Orders [a] before [b] by [sort] (missing values last, whichever way).
  int compareBy(List<KanbanSort> sort, Artifact a, Artifact b) {
    for (final s in sort) {
      final c = _compareOne(s.key, a, b, s.descending);
      if (c != 0) return c;
    }
    return 0;
  }

  int _compareOne(String key, Artifact a, Artifact b, bool descending) {
    final x = valuesOf(a, key).firstOrNull, y = valuesOf(b, key).firstOrNull;
    if (x == null || y == null) return x == y ? 0 : (x == null ? 1 : -1);
    int rank(String v) {
      final options = switch (key) {
        'status' => [for (final t in schema.types.values) ...t.statuses.map((s) => s.value)],
        'type' => schema.types.keys.toList(),
        _ => schema.fields[key]?.options.map((o) => o.value).toList() ?? const <String>[],
      };
      return options.indexOf(v);
    }

    final rx = rank(x), ry = rank(y);
    final c = rx >= 0 && ry >= 0
        ? rx.compareTo(ry)
        : key == 'folder' || schema.fields[key]?.kind == FieldKind.link
        ? _compareText(artifact(x)?.title ?? x, artifact(y)?.title ?? y)
        : _compareText(x, y);
    return descending ? -c : c;
  }

  static int _compareText(String x, String y) {
    final a = num.tryParse(x), b = num.tryParse(y);
    if (a != null && b != null) return a.compareTo(b);
    return x.toLowerCase().compareTo(y.toLowerCase());
  }

  /// The documents in [kanban]'s scope: what a view of source `scope`
  /// draws from besides its cards.
  bool inScope(Kanban kanban, String kanbanId, Artifact a) {
    if (a.id == kanbanId) return false;
    if (a.kind == ArtifactKind.folder || a.kind == ArtifactKind.board || a.kind == ArtifactKind.kanban) return false;
    if (kanban.scope.tag case final t? when !a.hasTag(t)) return false;
    if (kanban.scope.type case final t? when a.type != t) return false;
    if (kanban.scope.folder case final f? when !ancestors(a.id).any((x) => x.id == f)) return false;
    return true;
  }

  /// The size of a card showing Kanban [kanbanId] on a whiteboard, at
  /// board scale: view [view] (null: its first), each group a column with
  /// its first five cards, or with [counts] only each group's title and
  /// count.
  (double, double) kanbanCardSize(String kanbanId, {String? view, bool counts = false}) {
    final kanban = readKanban(kanbanId);
    final KanbanView v;
    try {
      v = viewOf(kanban, view);
    } on ProjectException {
      return estimateKanbanCardSize(kanban);
    }
    final groups = resolveViewOf(kanbanId, kanban, v).groups;
    final n = math.max(groups.length, 1);
    if (counts) {
      final width = n * (kanbanCountWidth + kanbanColumnGap) - kanbanColumnGap + 2 * kanbanPadding + 8;
      return (width.roundToDouble(), 56 + 2 * kanbanPadding + 8 + 76);
    }
    final width = n * (kanbanColumnWidth + kanbanColumnGap) - kanbanColumnGap + 2 * kanbanPadding + 8;
    final longest = groups.fold(0, (m, g) => math.max(m, g.cards.toSet().length));
    const cards = 5;
    final height = 56 + 2 * kanbanPadding + 8 + 44 + math.min(longest, cards) * 120 + (longest > cards ? 24 : 0);
    return (width.roundToDouble(), height.clamp(320, 1000).roundToDouble());
  }

  /// View [view] of Kanban [kanbanId] worked out (see [ViewGroups]).
  ViewGroups resolveView(String kanbanId, {String? view}) {
    final kanban = readKanban(kanbanId);
    return resolveViewOf(kanbanId, kanban, viewOf(kanban, view));
  }

  /// [view] of [kanban] (as [readKanban] gives it) worked out.
  ViewGroups resolveViewOf(String kanbanId, Kanban kanban, KanbanView view) {
    // The cards, in the board's order, then the rest of the scope.
    final onBoard = <String>[
      for (final c in kanban.columns) ...c.cards,
    ];
    final ids = <String>{...onBoard};
    if (view.source == KanbanSource.scope) {
      final more = [
        for (final a in artifacts)
          if (!ids.contains(a.id) && inScope(kanban, kanbanId, a)) a,
      ]..sort((x, y) => x.created.compareTo(y.created));
      ids.addAll(more.map((a) => a.id));
    }
    if (view.filter.trim().isNotEmpty) {
      final matching = {for (final h in find(parseQuery(view.filter), limit: 0).hits) h.artifact.id};
      ids.retainWhere(matching.contains);
    }
    final cards = [for (final id in ids) ?artifact(id)];
    final byId = {for (final a in cards) a.id: a};

    List<String> ordered(List<String> manual, Iterable<Artifact> members) {
      final list = members.toList();
      if (view.sort.isNotEmpty) {
        list.sort((x, y) => compareBy(view.sort, x, y));
        return [for (final a in list) a.id];
      }
      final rank = {for (final (i, id) in manual.indexed) id: i};
      final board = {for (final (i, id) in onBoard.indexed) id: i};
      int pos(Artifact a) => rank[a.id] ?? (manual.length + (board[a.id] ?? onBoard.length));
      list.sort((x, y) {
        final c = pos(x).compareTo(pos(y));
        return c != 0 ? c : x.created.compareTo(y.created);
      });
      return [for (final a in list) a.id];
    }

    // Groups: the Kanban's columns, or the values of a property.
    final groups = <({String key, String title, String? color, String? column, List<String> cards})>[];
    if (view.group == null) {
      for (final c in kanban.columns) {
        groups.add((
          key: c.id,
          title: c.title,
          color: null,
          column: c.id,
          cards: ordered(c.cards, [for (final id in c.cards) ?byId[id]]),
        ));
      }
      final placed = onBoard.toSet();
      final off = [for (final a in cards) if (!placed.contains(a.id)) a];
      if (view.source == KanbanSource.scope) {
        groups.add((key: '', title: 'Not on this Kanban', color: null, column: null, cards: ordered(const [], off)));
      }
    } else {
      final key = view.group!;
      for (final g in groupsBy(key, cards, type: kanban.scope.type)) {
        final members = cards.where((a) {
          final v = valuesOf(a, key);
          return g.key.isEmpty ? v.isEmpty : v.contains(g.key);
        });
        groups.add((
          key: g.key,
          title: g.title,
          color: g.color,
          column: null,
          cards: ordered(view.order[g.key] ?? const [], members),
        ));
      }
    }

    // Lanes: one, or the values of the sub-group.
    final sub = view.subgroup;
    var lanes = sub == null
        ? [(key: '', title: '', color: null as String?)]
        : groupsBy(sub, cards, type: kanban.scope.type);
    List<String> laneCards(List<String> ids, String lane) => sub == null
        ? ids
        : [
            for (final id in ids)
              if (lane.isEmpty ? valuesOf(byId[id]!, sub).isEmpty : valuesOf(byId[id]!, sub).contains(lane)) id,
          ];
    if (view.hideEmpty && sub != null) {
      lanes = [
        for (final l in lanes)
          if (groups.any((g) => laneCards(g.cards, l.key).isNotEmpty)) l,
      ];
    }
    final shown = <String>{};
    final out = <ViewGroup>[];
    for (final g in groups) {
      if (view.hidden.contains(g.key)) continue;
      // An empty "none" group says nothing: shown only when it holds cards.
      if (g.cards.isEmpty && (view.hideEmpty || (g.key.isEmpty && g.column == null))) continue;
      shown.addAll(g.cards);
      out.add(
        ViewGroup(
          key: g.key,
          title: g.title,
          color: g.color,
          column: g.column,
          lanes: [for (final l in lanes) (key: l.key, cards: laneCards(g.cards, l.key))],
        ),
      );
    }
    return ViewGroups(view: view, groups: out, lanes: lanes, total: shown.length);
  }

  /// Moves card [artifactId] in view [viewId] of Kanban [kanbanId] from
  /// group [fromGroup] (and lane [fromLane]) to group [toGroup] (and lane
  /// [toLane]), before card [before] (else last). Landing in another group
  /// or lane gives the card its value, as a tied column does: a status (by
  /// its type's transitions), a type, a tag in place of the one it left, a
  /// folder, a field's value; '' takes the value off. Grouped by the
  /// Kanban's columns, it moves between them (group '' is off the Kanban).
  void moveInView(
    String kanbanId,
    String? viewId,
    String artifactId, {
    String? fromGroup,
    required String toGroup,
    String? fromLane,
    String? toLane,
    String? before,
  }) {
    var kanban = readKanban(kanbanId);
    final view = viewOf(kanban, viewId);
    if (view.subgroup case final sub? when toLane != null && toLane != fromLane) {
      _giveValue(artifactId, sub, from: fromLane, to: toLane);
    }
    if (view.group == null) {
      if (toGroup.isEmpty) {
        if (kanban.columnOf(artifactId) != null) removeFromKanban(kanbanId, artifactId);
        return;
      }
      final column = kanban.column(toGroup) ?? (throw ProjectException('No column "$toGroup" on this Kanban'));
      final at = before == null ? -1 : column.cards.indexOf(before);
      placeOnKanban(kanbanId, artifactId, column: column.id, index: at < 0 ? null : at);
      return;
    }
    if (toGroup != fromGroup) _giveValue(artifactId, view.group!, from: fromGroup, to: toGroup);
    if (view.sort.isNotEmpty) return;
    // The hand-made order of the group it is in now.
    kanban = readKanban(kanbanId);
    final now = viewOf(kanban, viewId);
    // Across lanes: the group's order is one list.
    final flat = KanbanView.fromJson(now.toJson())
      ..subgroup = null
      ..hidden.clear();
    final group = resolveViewOf(kanbanId, kanban, flat).groups.where((g) => g.key == toGroup).firstOrNull;
    final list = [...{...?group?.cards}]..remove(artifactId);
    final at = before == null ? -1 : list.indexOf(before);
    list.insert(at < 0 ? list.length : at, artifactId);
    now.order[toGroup] = list;
    writeKanban(kanbanId, kanban);
  }

  /// Gives [artifactId] value [to] of property [key] in place of [from]
  /// ('' or null: none).
  void _giveValue(String artifactId, String key, {String? from, String? to}) {
    final a = require(artifactId);
    final old = from == null || from.isEmpty ? null : from;
    final value = to == null || to.isEmpty ? null : to;
    switch (key) {
      case 'status':
        if (value == null) throw ProjectException('A typed document always has a status');
        if (a.type == null) throw ProjectException('"${a.title}" has no type, so no status');
        setStatus(a.id, value);
      case 'type':
        value == null ? setFields(a.id, clearType: true) : setFields(a.id, type: value);
      case 'tags':
        final tags = [...a.tags]..remove(old);
        if (value != null && !tags.contains(value)) tags.add(value);
        updateArtifact(a.id, tags: tags);
      case 'folder':
        moveArtifact(a.id, parent: value);
      default:
        final def = schema.fields[key] ?? (throw ProjectException('There is no field "$key"'));
        switch (def.kind) {
          case FieldKind.choices:
            final now = [for (final v in (a.fields[key] as List? ?? const [])) '$v']..remove(old);
            if (value != null && !now.contains(value)) now.add(value);
            setFields(a.id, values: {key: now.isEmpty ? null : now});
          case FieldKind.checkbox:
            setFields(a.id, values: {key: value == 'true'});
          case FieldKind.number:
            setFields(a.id, values: {key: value == null ? null : num.tryParse(value) ?? value});
          default:
            setFields(a.id, values: {key: value});
        }
    }
  }

  /// Adds view [view] to Kanban [kanbanId], or replaces the one of its id.
  /// The first view added to a Kanban without views keeps its columns as a
  /// view before it, so nothing is lost from sight, unless [keepColumns] is
  /// false (the columns themselves being changed into the view).
  KanbanView saveKanbanView(String kanbanId, KanbanView view, {bool keepColumns = true}) {
    if (view.id.isEmpty) throw ProjectException('A view needs an id');
    final kanban = readKanban(kanbanId);
    final at = kanban.views.indexWhere((v) => v.id == view.id);
    if (at >= 0) {
      kanban.views[at] = view;
    } else {
      if (keepColumns && kanban.views.isEmpty && view.group != null) kanban.views.add(KanbanView(id: 'v${newId(5)}', name: 'Columns'));
      kanban.views.add(view);
    }
    writeKanban(kanbanId, kanban);
    return view;
  }

  /// Takes view [viewId] off Kanban [kanbanId].
  void deleteKanbanView(String kanbanId, String viewId) {
    final kanban = readKanban(kanbanId);
    final before = kanban.views.length;
    kanban.views.removeWhere((v) => v.id == viewId);
    if (kanban.views.length == before) throw ProjectException('No view "$viewId" on this Kanban');
    writeKanban(kanbanId, kanban);
  }

  /// Puts the views of Kanban [kanbanId] in the order of [ids].
  void reorderKanbanViews(String kanbanId, List<String> ids) {
    final kanban = readKanban(kanbanId);
    final rank = {for (final (i, id) in ids.indexed) id: i};
    kanban.views.sort((x, y) => (rank[x.id] ?? ids.length).compareTo(rank[y.id] ?? ids.length));
    writeKanban(kanbanId, kanban);
  }
}
